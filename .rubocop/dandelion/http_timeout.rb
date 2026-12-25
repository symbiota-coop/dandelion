module RuboCop
  module Cop
    module Dandelion
      # Every request to another service sets a timeout. The default is 60 seconds (none at all for the http gem), and Puma
      # has a few threads, so a service that stops answering would hold them all, and the site with them. For Faraday, set
      # `timeout` (and a shorter `open_timeout`) in the call or its block; for Net::HTTP, `read_timeout` and `open_timeout`
      # in `Net::HTTP.start`, as its shortcuts (`get_response`...) take none; for the http gem, start the chain with
      # `HTTP.timeout(connect:, write:, read:)`. Give a job that needs longer a longer one.
      #
      # It sees only a timeout set in the call itself: not one in an options hash built elsewhere, nor in a client
      # stored and configured later. Gems that make their own requests (Stripe, Mailgun, DIDKit...) set theirs.
      #
      # @example
      #   # bad
      #   Faraday.get(url)
      #   Faraday.new(url: API_URL) { |f| f.response :json }
      #   Net::HTTP.get_response(uri)
      #   Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
      #   HTTP.auth("Bearer #{token}").get(url)
      #
      #   # good
      #   Faraday.new(request: { open_timeout: 5, timeout: 10 }).get(url)
      #   Faraday.new(url: API_URL) { |f| f.options.timeout = 10 }
      #   Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
      #   HTTP.timeout(connect: 5, write: 10, read: 10).auth("Bearer #{token}").get(url)
      class HttpTimeout < Base
        FARADAY_MSG = 'Set a `timeout` (and `open_timeout`), in the call or its block.'
        NET_HTTP_MSG = 'Use `Net::HTTP.start` with an `open_timeout` and a `read_timeout`.'
        HTTP_GEM_MSG = 'Start the chain with `HTTP.timeout(connect: 5, write: 10, read: 10)`.'
        FARADAY_METHODS = %i[new get head post put patch delete].freeze
        NET_HTTP_METHODS = %i[new start get get_response get_print post post_form put].freeze
        # The http gem's requests and the chainable settings that start a client (`HTTP.merge` is a constant's Hash)
        HTTP_GEM_METHODS = %i[
          get head post put patch delete options request auth basic_auth headers accept follow via cookies use persistent
          encoding nodelay retriable base_uri
        ].freeze

        def_node_matcher :faraday?, '(send (const {nil? cbase} :Faraday) ...)'
        def_node_matcher :net_http?, '(send (const (const {nil? cbase} :Net) :HTTP) ...)'
        def_node_matcher :http_gem?, '(send (const {nil? cbase} :HTTP) ...)'

        def on_send(node)
          if faraday?(node) && FARADAY_METHODS.include?(node.method_name)
            add_offense(node, message: FARADAY_MSG) unless sets?(node, :timeout)
          elsif net_http?(node) && NET_HTTP_METHODS.include?(node.method_name)
            add_offense(node, message: NET_HTTP_MSG) unless node.method?(:start) && sets?(node, :read_timeout)
          elsif http_gem?(node) && HTTP_GEM_METHODS.include?(node.method_name)
            add_offense(node, message: HTTP_GEM_MSG) unless chain_times_out?(node)
          end
        end

        private

        # As an option (timeout: 10), or in the call's block (f.options.timeout = 10)
        def sets?(node, name)
          (node.block_node&.block_type? ? node.block_node : node).each_descendant(:sym, :send).any? do |child|
            child.sym_type? ? child.value == name && child.parent.pair_type? && child.parent.key.equal?(child) : child.method?(:"#{name}=")
          end
        end

        # HTTP.auth(x).timeout(10).get(url): a `.timeout` further along the same chain
        def chain_times_out?(node)
          current = node
          while (parent = current.parent)&.send_type? && parent.receiver.equal?(current)
            return true if parent.method?(:timeout)

            current = parent
          end
          false
        end
      end
    end
  end
end
