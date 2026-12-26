# OmniAuth strategy for signing in with Bluesky, using our own ATProto OAuth client
# (AtprotoOAuth), so the callback reaches /auth/atproto/callback as other providers'
# do, and any failure redirects to /auth/failure.
module OmniAuth
  module Strategies
    class Atproto
      include OmniAuth::Strategy

      # The sign-in in progress: its DID, authorization server, state, PKCE verifier and DPoP key
      FLOW_KEY = 'atproto.flow'.freeze

      option :name, 'atproto'

      # Seconds that all the requests of starting a sign-in, or of coming back from one, may take together
      def self.deadline = 10

      # Forgets any earlier sign-in before anything can fail, so a failed one never leaves a flow behind.
      # Only a POST, which OmniAuth has checked for our authenticity_token: whoever runs the authorization server
      # can send the browser straight back signed in as their identity, so a link from another site mustn't start one
      def request_phase
        session.delete(FLOW_KEY)
        return fail!(:invalid_request, AtprotoOAuth::Error.new(:invalid_request, 'Sign-in must be started by our form')) unless request.post?

        flow, authorization_url = limited { AtprotoOAuth.start(request.params['handle']) }
        session[FLOW_KEY] = flow
        redirect authorization_url
      rescue AtprotoOAuth::Error => e
        fail!(e.code, e)
      end

      # The flow is taken out of the session, so it's used once
      def callback_phase
        flow = session.delete(FLOW_KEY)
        @identity = limited { AtprotoOAuth.finish(flow, request.params) }
        super
      rescue AtprotoOAuth::Error => e
        fail!(e.code, e)
      end

      uid { @identity['did'] }

      # pds_host is the authorization server, as the omniauth-atproto gem we used before stored it
      info { { did: @identity['did'], pds_host: @identity['issuer'] } }

      private

      # Both phases fetch from servers named by whoever is signing in, which could answer a byte at a time (read_timeout
      # is for each read) and hold a web thread. Coming back is limited too, as a kept session cookie can be sent again.
      # Timeout is given no error class, so that a `rescue StandardError` inside, like DIDKit's, can't outlive it
      def limited(&)
        raise AtprotoOAuth::Error.new(:bluesky_busy, 'Too many Bluesky sign-ins') unless SiteLimit.allow?(:bluesky_sign_in)

        Timeout.timeout(self.class.deadline, &)
      rescue Timeout::Error
        raise AtprotoOAuth::Error.new(:timeout, 'Bluesky sign-in took too long')
      end
    end
  end
end
