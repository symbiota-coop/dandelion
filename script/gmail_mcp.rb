#!/usr/bin/env ruby
# A Gmail MCP server for the user query replies workflow (.github/workflows/user-query-replies.yml): it lists and reads
# inbox threads and drafts replies, but can't send. It builds each draft's MIME itself, as the agents got it wrong
# (Gmail's own MCP rewrites links, and email.generator folds In-Reply-To so Gmail drops the draft from the thread).
# Only the standard library, so it runs without bundle install:
#
#   ruby script/gmail_mcp.rb              serves MCP over stdio
#   ruby script/gmail_mcp.rb count QUERY  prints how many messages match a Gmail search (up to 100)
#
# Needs GMAIL_CLIENT_ID, GMAIL_CLIENT_SECRET and GMAIL_REFRESH_TOKEN, a refresh token with the gmail.modify scope for
# stephen@dandelion.events (script/gmail_refresh_token.rb gets one)
require 'cgi/escape'
require 'json'
require 'net/http'
require 'time'

class Gmail
  class Error < StandardError; end

  API = 'https://gmail.googleapis.com/gmail/v1/users/me'.freeze
  FROM = 'Stephen Reid <stephen@dandelion.events>'.freeze
  # Stephen forwards customers' emails from here to have replies drafted to them (the customer, not him)
  FORWARDER = 'stephen@symbiota.coop'.freeze
  FORWARD_MARKER = /^(?:-+ ?Forwarded message ?-+|Begin forwarded message:)[ \t]*\n/i
  # A single address, as a dot-atom local part (so an apostrophe, asterisk or plus stays in it) and a domain
  MAILBOX = %r{\A[a-z0-9!#$%&'*+/=?^_`{|}~-]+(?:\.[a-z0-9!#$%&'*+/=?^_`{|}~-]+)*@[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+\z}i
  # `Name <address>`, capturing the address. A From can list several mailboxes, so outside quotes the name can't hold
  # what would end one or start another (`jo@example.test, Sam <sam@example.test>`): a semicolon, colon, @ or
  # backslash. A comma alone is fine, as without an @ there's no other address before it, and Gmail's forwards leave
  # the quotes off a name like `Neil, Jo`
  NAMED_MAILBOX = /\A(?:"(?:[^"\\<>]|\\[^<>])*"|[^"\\<>;:@])*<([^<>]*)>\z/
  MAX_TEXT = 20_000 # characters of each message get_thread returns
  QUOTE_STYLE = 'margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex'.freeze
  # The tags the agent's HTML can keep, without attributes but for a link's http(s) or mailto href: an <img>, a
  # stylesheet or a font would load when the draft's opened, sending whatever an email got the agent to put in its URL
  DRAFT_TAGS = %w[a b br em i li ol p strong u ul].freeze

  def initialize(client_id:, client_secret:, refresh_token:)
    @client_id = client_id
    @client_secret = client_secret
    @refresh_token = refresh_token
  end

  def count(query)
    (request(:get, 'messages', params: { q: query, maxResults: 100 })['messages'] || []).size
  end

  def list_threads(query, max_results)
    threads = request(:get, 'threads', params: { q: query, maxResults: max_results })['threads'] || []
    threads.map do |t|
      messages = request(:get, "threads/#{t['id']}", params: { format: 'metadata', metadataHeaders: %w[From Subject Date] })['messages']
      latest = messages.reject { |m| draft?(m) }.last
      {
        thread_id: t['id'],
        subject: header(messages.first, 'Subject'),
        messages: messages.count { |m| !draft?(m) },
        latest_from: header(latest, 'From'),
        latest_date: header(latest, 'Date'),
        latest_is_mine: sent?(latest),
        has_draft: messages.any? { |m| draft?(m) },
        snippet: CGI.unescapeHTML(latest['snippet'].to_s)
      }
    end
  end

  def get_thread(thread_id)
    request(:get, "threads/#{thread_id}", params: { format: 'full' })['messages'].reject { |m| draft?(m) }.map do |m|
      {
        from: header(m, 'From'),
        to: header(m, 'To'),
        cc: header(m, 'Cc'),
        date: header(m, 'Date'),
        subject: header(m, 'Subject'),
        mine: sent?(m),
        forwarded_from: forwarded(m)&.dig(:from),
        forward_problem: forward_problem(m),
        text: text(m)[0, MAX_TEXT]
      }.compact
    end
  end

  # Replies to the latest message in the thread, quoting it as Gmail does. When that's a customer's email Stephen
  # forwarded from FORWARDER, it replies to the customer instead, quoting their email
  def create_draft(thread_id, html)
    messages = request(:get, "threads/#{thread_id}", params: { format: 'full' })['messages']
    raise Error, 'This thread already has a draft' if messages.any? { |m| draft?(m) }

    inbound = messages.last
    raise Error, 'The latest message in this thread is yours' if sent?(inbound)

    message_id = one_line(header(inbound, 'Message-ID'))
    raise Error, 'The latest message has no Message-ID' unless message_id

    original = forwarded(inbound)
    problem = forward_problem(inbound)
    raise Error, problem if problem

    to = original ? original[:from] : one_line(header(inbound, 'Reply-To') || header(inbound, 'From'))
    subject = one_line(original ? original[:subject] : header(inbound, 'Subject')).to_s.sub(/\A(fwd?|fw):\s*/i, '')
    subject = "Re: #{subject}" unless subject.match?(/\Are:/i)
    mime = [
      "From: #{FROM}",
      "To: #{encode_address(to)}",
      "Subject: #{encode_words(subject)}",
      "In-Reply-To: #{message_id}",
      "References: #{[one_line(header(inbound, 'References')), message_id].compact.join(' ')}",
      'MIME-Version: 1.0',
      'Content-Type: text/html; charset=UTF-8',
      'Content-Transfer-Encoding: quoted-printable',
      '',
      quoted_printable("#{sanitize(html)}<br><br>#{original ? quote_forwarded(original) : quote(inbound)}")
    ].join("\r\n")

    draft = request(:post, 'drafts', body: { message: { raw: base64url(mime), threadId: thread_id } })
    saved = request(:get, "drafts/#{draft['id']}", params: { format: 'raw' })['message']
    unless saved['threadId'] == thread_id && unbase64url(saved['raw']).match?(/^In-Reply-To: #{Regexp.escape(message_id)}\r?$/i)
      request(:delete, "drafts/#{draft['id']}")
      raise Error, "Gmail didn't keep the draft in the thread, so it was deleted"
    end
    { draft_id: draft['id'], thread_id:, to:, subject: }
  end

  private

  def request(method, path, params: {}, body: nil)
    uri = URI("#{API}/#{path}")
    uri.query = URI.encode_www_form(params) if params.any?
    req = Net::HTTP.const_get(method.capitalize).new(uri)
    req['Authorization'] = "Bearer #{access_token}"
    if body
      req['Content-Type'] = 'application/json'
      req.body = body.to_json
    end
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 60) { |http| http.request(req) }
    raise Error, "Gmail #{method.upcase} #{path}: #{res.code} #{res.body}" unless res.is_a?(Net::HTTPSuccess)

    res.body.to_s.empty? ? {} : JSON.parse(res.body)
  end

  # Access tokens last an hour, so refresh one a minute early
  def access_token
    return @access_token if @access_token && Time.now < @expires_at

    uri = URI('https://oauth2.googleapis.com/token')
    req = Net::HTTP::Post.new(uri)
    req.set_form_data(client_id: @client_id, client_secret: @client_secret, refresh_token: @refresh_token, grant_type: 'refresh_token')
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 60) { |http| http.request(req) }
    raise Error, "Couldn't refresh the Gmail access token: #{res.code} #{res.body}" unless res.is_a?(Net::HTTPSuccess)

    token = JSON.parse(res.body)
    @expires_at = Time.now + token['expires_in'].to_i - 60
    @access_token = token['access_token']
  end

  # Keeps DRAFT_TAGS and escapes everything else, so a tag it doesn't know comes out as text
  def sanitize(html)
    html = html.to_s.gsub(%r{<(script|style)\b.*?</\1\s*>}mi, '').gsub(/<!--.*?-->/m, '')
    html.split(%r{(</?[a-z][a-z0-9]*\b[^<>]*>)}i).map do |piece|
      closing, name, attributes = piece.match(%r{\A<(/?)([a-z][a-z0-9]*)\b([^<>]*)>\z}i)&.captures
      name = name&.downcase
      if !DRAFT_TAGS.include?(name) then name ? '' : CGI.escapeHTML(CGI.unescapeHTML(piece))
      elsif !closing.empty? then "</#{name}>"
      elsif name == 'a' then link(attributes)
      else "<#{name}>"
      end
    end.join
  end

  def link(attributes)
    href = CGI.unescapeHTML(attributes.match(/\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/i)&.captures&.compact&.first.to_s).strip
    href.match?(%r{\A(https?://|mailto:)[^\s<>"]+\z}i) ? %(<a href="#{CGI.escapeHTML(href)}">) : '<a>'
  end

  def header(message, name)
    message.dig('payload', 'headers')&.find { |h| h['name'].casecmp?(name) }&.dig('value')
  end

  # The address in a From like `Name <address>` or a bare `address`, or nil when it isn't exactly one address, rather
  # than a guess at part of one (a draft to a guess would go to someone else)
  def address(value)
    value = value.to_s.strip
    email = value.count('<').zero? && value.count('>').zero? ? value : value[NAMED_MAILBOX, 1].to_s.strip
    email.downcase if email.match?(MAILBOX)
  end

  # The customer's email in a forward from FORWARDER: who sent it, when, its subject and its text. Only for a message
  # Gmail's own Authentication-Results (the topmost, as Gmail adds its own above any the sender wrote) say passed a
  # DKIM signature of FORWARDER's domain, as anyone can write its address in a From. Gmail writes the sender's envelope
  # address in raw (in an SPF clause, which may come before DKIM's when it fails), and a quoted local part can hold any
  # text, "dkim=pass header.i=@<domain>" included, so only what's before the first quote or backslash is read: an
  # unquoted address can't hold the spaces the result needs, and the signature's own header.i comes before its
  # header.b, which Gmail quotes when it holds a + or /
  def forwarded(message)
    return unless address(header(message, 'From')) == FORWARDER

    results = one_line(header(message, 'Authentication-Results')).to_s[/\A[^"\\]*/]
    domain = Regexp.escape(FORWARDER.split('@').last)
    return unless results.start_with?('mx.google.com;') && results.match?(/\bdkim=pass header\.i=@#{domain}(?![\w.-])/i)

    _, after = text(message).gsub("\r\n", "\n").split(FORWARD_MARKER, 2)
    return unless after

    headers, body = after.sub(/\A\s*\n/, '').split(/\n[ \t]*\n/, 2)
    fields = headers.to_s.scan(/^([A-Za-z-]+):[ \t]*(.*)$/).to_h { |name, value| [name.downcase, value.strip] }
    # The whole address or none (create_draft refuses a forward without one), and a name without the characters that
    # would add another
    email = address(fields['from'])
    name = fields['from'].to_s[/\A([^<]*)</, 1].to_s.delete('"<>,;:@\\\\*').strip
    from = name.empty? ? email : "#{name} <#{email}>" if email
    { from:, date: fields['date'], subject: fields['subject'], text: body.to_s.strip }
  end

  # Why a message from FORWARDER has no customer to reply to, or nil if it has one or is from someone else
  def forward_problem(message)
    return unless address(header(message, 'From')) == FORWARDER

    original = forwarded(message)
    if !original
      "This message is from #{FORWARDER}, but isn't a forward that Gmail verified came from it"
    elsif !original[:from]
      "Couldn't read a single address in the forwarded email's From, so there's no one to reply to"
    end
  end

  def draft?(message) = message['labelIds'].to_a.include?('DRAFT')
  def sent?(message) = message['labelIds'].to_a.include?('SENT')

  # Unfolds a header and drops line breaks, so a value can't add headers of its own
  def one_line(value) = value&.gsub(/\s+/, ' ')&.strip

  def part(payload, mime_type)
    return payload if payload['mimeType'] == mime_type && payload.dig('body', 'data')

    payload['parts'].to_a.each do |p|
      found = part(p, mime_type)
      return found if found
    end
    nil
  end

  def decode(part)
    data = unbase64url(part.dig('body', 'data'))
    charset = part['headers'].to_a.find { |h| h['name'].casecmp?('Content-Type') }&.dig('value')&.[](/charset="?([\w.:-]+)/i, 1)
    begin
      data.force_encoding(Encoding.find(charset || 'UTF-8'))
    rescue ArgumentError
      data.force_encoding('UTF-8')
    end
    data.encode('UTF-8', invalid: :replace, undef: :replace).scrub
  end

  def text(message)
    if (plain = part(message['payload'], 'text/plain'))
      decode(plain)
    elsif (html = part(message['payload'], 'text/html'))
      # Any < or > left after the tags go (a stray one, or one a nested tag like <scr<script></script>ipt> leaves) is
      # dropped too, as text's own are escaped as &lt; and &gt;
      stripped = decode(html).gsub(%r{<(style|script)\b.*?</\1>}mi, '').gsub(%r{<br\s*/?>|</(p|div|tr|li|h\d)>}i, "\n").gsub(/<[^>]*>/, '')
      CGI.unescapeHTML(stripped.gsub(/[<>]/, '')).gsub(/\n{3,}/, "\n\n").strip
    else
      ''
    end
  end

  # The message's HTML (or its text, as HTML) inside a Gmail quote, without its images, whose parts aren't attached
  def quote(message)
    body = if (html = part(message['payload'], 'text/html'))
             decoded = decode(html)
             decoded[%r{<body\b[^>]*>(.*)</body>}mi, 1] || decoded
           else
             CGI.escapeHTML(text(message)).gsub("\n", '<br>')
           end
    date = begin
      Time.rfc2822(header(message, 'Date')).strftime('%a, %-d %b %Y at %H:%M')
    rescue ArgumentError, TypeError
      header(message, 'Date')
    end
    attribution = CGI.escapeHTML("On #{date}, #{one_line(header(message, 'From'))} wrote:")
    %(<div class="gmail_quote"><div dir="ltr" class="gmail_attr">#{attribution}<br></div>) +
      %(<blockquote class="gmail_quote" style="#{QUOTE_STYLE}">#{body.gsub(/<img\b[^>]*>/i, '')}</blockquote></div>)
  end

  # A forwarded email's text inside a Gmail quote, as if replying to the email itself
  def quote_forwarded(original)
    attribution = CGI.escapeHTML("On #{one_line(original[:date]) || 'an earlier date'}, #{original[:from]} wrote:")
    %(<div class="gmail_quote"><div dir="ltr" class="gmail_attr">#{attribution}<br></div>) +
      %(<blockquote class="gmail_quote" style="#{QUOTE_STYLE}">#{CGI.escapeHTML(original[:text]).gsub("\n", '<br>')}</blockquote></div>)
  end

  def encode_words(value) = value.ascii_only? ? value : "=?UTF-8?B?#{[value].pack('m0')}?="

  def encode_address(value)
    return value if value.ascii_only?

    name, address = value.match(/\A(.*?)\s*(<[^>]+>)\z/)&.captures
    address ? "#{encode_words(name.delete('"'))} #{address}" : value
  end

  # pack('M') breaks lines with bare LFs, and MIME wants CRLF
  def quoted_printable(html) = [html.gsub("\r\n", "\n")].pack('M').gsub("\n", "\r\n")

  def base64url(data) = [data].pack('m0').tr('+/', '-_')
  def unbase64url(data) = data.to_s.tr('-_', '+/').unpack1('m')
end

module GmailMCP
  TOOLS = [
    {
      name: 'list_threads',
      description: 'Lists the Gmail threads matching a search, newest first, with who sent the latest message, whether ' \
                   "it's yours and whether the thread has a draft",
      inputSchema: {
        type: 'object',
        properties: {
          query: { type: 'string', description: 'A Gmail search, e.g. in:inbox newer_than:1d' },
          max_results: { type: 'integer', description: 'At most this many threads (default 25)' }
        },
        required: ['query']
      }
    },
    {
      name: 'get_thread',
      description: "Reads a thread's messages, oldest first, as text, without its drafts",
      inputSchema: { type: 'object', properties: { thread_id: { type: 'string' } }, required: ['thread_id'] }
    },
    {
      name: 'create_draft',
      description: "Drafts a reply in the thread to its latest message, from #{Gmail::FROM}, quoting that message " \
                   "below it, or, when that is a customer's email forwarded from #{Gmail::FORWARDER}, to the customer, " \
                   'quoting their email. Refuses a thread that already has a draft or whose latest message is yours. It only drafts: ' \
                   'nothing is sent',
      inputSchema: {
        type: 'object',
        properties: {
          thread_id: { type: 'string' },
          html: { type: 'string', description: 'The reply alone, as HTML: <br><br> between paragraphs and <a href> for ' \
                                               'links. Only <a href>, <b>, <br>, <em>, <i>, <p>, <strong>, <u> and lists are kept' }
        },
        required: %w[thread_id html]
      }
    }
  ].freeze

  def self.serve(gmail)
    $stdout.sync = true
    $stdin.each_line do |line|
      message = JSON.parse(line)
      next unless message.key?('id') # notifications get no response

      result = case message['method']
               when 'initialize'
                 { protocolVersion: message.dig('params', 'protocolVersion') || '2025-06-18', capabilities: { tools: {} },
                   serverInfo: { name: 'gmail', version: '1.0.0' } }
               when 'ping' then {}
               when 'tools/list' then { tools: TOOLS }
               when 'tools/call' then call(gmail, message.dig('params', 'name'), message.dig('params', 'arguments') || {})
               end
      response = result ? { result: } : { error: { code: -32_601, message: "Unknown method #{message['method']}" } }
      puts({ jsonrpc: '2.0', id: message['id'] }.merge(response).to_json)
    end
  end

  def self.call(gmail, name, args)
    value = case name
            when 'list_threads' then gmail.list_threads(args.fetch('query'), args['max_results'] || 25)
            when 'get_thread' then gmail.get_thread(args.fetch('thread_id'))
            when 'create_draft' then gmail.create_draft(args.fetch('thread_id'), args.fetch('html'))
            else raise Gmail::Error, "Unknown tool #{name}"
            end
    { content: [{ type: 'text', text: JSON.pretty_generate(value) }] }
  rescue Gmail::Error, KeyError, IOError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError => e
    { content: [{ type: 'text', text: e.message }], isError: true }
  end
end

if $PROGRAM_NAME == __FILE__ # test/integrations/gmail_mcp_test.rb loads it
  gmail = Gmail.new(client_id: ENV.fetch('GMAIL_CLIENT_ID'), client_secret: ENV.fetch('GMAIL_CLIENT_SECRET'),
                    refresh_token: ENV.fetch('GMAIL_REFRESH_TOKEN'))
  case ARGV
  in ['count', query] then puts gmail.count(query)
  in [] then GmailMCP.serve(gmail)
  end
end
