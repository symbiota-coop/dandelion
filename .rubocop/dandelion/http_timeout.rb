module RuboCop
  module Cop
    module Dandelion
      # Every request to another service sets a timeout. The default is 60 seconds, and Puma has a few threads, so a service
      # that stops answering would hold them all, and the site with them. For Faraday, set `timeout` (and a shorter
      # `open_timeout`) in the call or its block; for Net::HTTP, `read_timeout` and `open_timeout` in `Net::HTTP.start`, as
      # its shortcuts (`get_response`...) take none. Give a job that needs longer a longer one.
      #
      # @example
      #   # bad
      #   Faraday.get(url)
      #   Faraday.new(url: API_URL) { |f| f.response :json }
      #   Net::HTTP.get_response(uri)
      #   Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
      #
      #   # good
      #   Faraday.new(request: { open_timeout: 5, timeout: 10 }).get(url)
      #   Faraday.new(url: API_URL) { |f| f.options.timeout = 10 }
      #   Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
      class HttpTimeout < Base
        FARADAY_MSG = 'Set a `timeout` (and `open_timeout`), in the call or its block.'
        NET_HTTP_MSG = 'Use `Net::HTTP.start` with an `open_timeout` and a `read_timeout`.'
        FARADAY_METHODS = %i[new get head post put patch delete].freeze
        NET_HTTP_METHODS = %i[new start get get_response get_print post post_form put].freeze

        def_node_matcher :faraday?, '(send (const {nil? cbase} :Faraday) ...)'
        def_node_matcher :net_http?, '(send (const (const {nil? cbase} :Net) :HTTP) ...)'

        def on_send(node)
          if faraday?(node) && FARADAY_METHODS.include?(node.method_name)
            add_offense(node, message: FARADAY_MSG) unless sets?(node, :timeout)
          elsif net_http?(node) && NET_HTTP_METHODS.include?(node.method_name)
            add_offense(node, message: NET_HTTP_MSG) unless node.method?(:start) && sets?(node, :read_timeout)
          end
        end

        private

        # As an option (timeout: 10), or in the call's block (f.options.timeout = 10)
        def sets?(node, name)
          (node.block_node&.block_type? ? node.block_node : node).each_descendant(:sym, :send).any? do |child|
            child.sym_type? ? child.value == name && child.parent.pair_type? && child.parent.key.equal?(child) : child.method?(:"#{name}=")
          end
        end
      end
    end
  end
end
