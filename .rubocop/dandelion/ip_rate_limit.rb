module RuboCop
  module Cop
    module Dandelion
      # Don't key a rate limit by IP. Serious attacks come through residential proxies, a new IP each request, so a
      # limit per IP holds back only the people who share one (an office, a university, a mobile network). Limit by what
      # an attacker can't rotate as cheaply: the account making the request (`AccountLimit`) or the address on the
      # receiving end (`RecipientLimit`). A blocklist of IPs we've seen misbehave is another matter, and isn't flagged.
      #
      # @example
      #   # bad
      #   Rack::Attack.throttle('uploads', limit: 10, period: 600) { |request| request.ip if request.post? }
      #
      #   # good
      #   halt 429 unless AccountLimit.allow?(:upload, current_account)
      class IpRateLimit < Base
        MSG = "Don't rate limit by IP, which residential proxies rotate: limit by account (`AccountLimit`) or recipient (`RecipientLimit`)."
        IP_HEADERS = %w[REMOTE_ADDR HTTP_CF_CONNECTING_IP HTTP_X_FORWARDED_FOR HTTP_X_REAL_IP].freeze
        IP_METHODS = %i[ip remote_ip real_ip].freeze
        RESTRICT_ON_SEND = %i[throttle].freeze

        def_node_matcher :rack_attack_throttle?, '(send (const (const {nil? cbase} :Rack) :Attack) :throttle ...)'

        def on_send(node)
          return unless rack_attack_throttle?(node)

          block = node.block_node || node.last_argument&.then { |arg| arg if arg.block_pass_type? }
          add_offense(node) if block && uses_ip?(block)
        end

        private

        def uses_ip?(node)
          node.each_descendant(:send, :str).any? do |child|
            if child.str_type?
              IP_HEADERS.include?(child.value)
            else
              IP_METHODS.include?(child.method_name) || (child.method?(:call) && ip_lambda?(child.receiver))
            end
          end
        end

        # A lambda that finds the IP, like rack_attack_throttle.rb's real_ip
        def ip_lambda?(node)
          node&.lvar_type? && node.children.first.to_s.match?(/(\A|_)ip\z/)
        end
      end
    end
  end
end
