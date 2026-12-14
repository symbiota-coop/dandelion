require_relative '../test_config'
require_relative '../../script/gmail_mcp'

# The Gmail MCP server of the user query replies workflow (script/gmail_mcp.rb): a customer's email Stephen forwards from
# Gmail::FORWARDER is replied to the customer only when Gmail's own Authentication-Results say the forward came from
# FORWARDER's domain, read clause by clause, so text the sender chose (its envelope address, which Gmail writes in raw)
# can't pass for a result. Gmail's API is faked
class IntegrationsGmailMcpTest < ActiveSupport::TestCase
  THREAD_ID = 'thread1'.freeze
  CUSTOMER = 'Some Customer <customer@example.com>'.freeze

  GMAIL_DKIM_PASS = 'mx.google.com; ' \
                    'dkim=pass header.i=@symbiota.coop header.s=google header.b=AbC+/123; ' \
                    'spf=pass (google.com: domain of stephen@symbiota.coop designates 209.85.220.41 as permitted sender) ' \
                    'smtp.mailfrom=stephen@symbiota.coop; ' \
                    'dmarc=pass (p=NONE sp=NONE dis=NONE) header.from=symbiota.coop'.freeze

  # Gmail's API as Gmail does it: the thread's messages, and the drafts it saves, kept in the thread
  def gmail_with(message)
    drafts = {}
    Gmail.new(client_id: 'id', client_secret: 'secret', refresh_token: 'token').tap do |gmail|
      gmail.define_singleton_method(:request) do |method, path, params: {}, body: nil| # rubocop:disable Lint/UnusedBlockArgument -- the real request's signature
        case [method, path]
        in [:get, "threads/#{THREAD_ID}"] then { 'messages' => [message] }
        in [:post, 'drafts']
          drafts['draft1'] = body[:message]
          { 'id' => 'draft1' }
        in [:get, 'drafts/draft1'] then { 'message' => { 'threadId' => drafts['draft1'][:threadId], 'raw' => drafts['draft1'][:raw] } }
        end
      end
      gmail.define_singleton_method(:drafts) { drafts }
    end
  end

  # An email from Stephen's symbiota.coop address forwarding a customer's, with the topmost Authentication-Results given
  def forward(authentication_results)
    body = "Could you reply to this?\n\n---------- Forwarded message ---------\nFrom: #{CUSTOMER}\n" \
           "Date: Mon, 14 Dec 2026 10:00:00 +0000\nSubject: Help with tickets\n\nHow do I get a refund?\n"
    headers = { 'Authentication-Results' => authentication_results, 'From' => 'Stephen Reid <stephen@symbiota.coop>',
                'To' => 'stephen@dandelion.events', 'Subject' => 'Fwd: Help with tickets', 'Message-ID' => '<fwd1@mail.gmail.com>' }
    { 'id' => 'message1', 'threadId' => THREAD_ID, 'labelIds' => %w[INBOX],
      'payload' => { 'mimeType' => 'text/plain', 'headers' => headers.map { |name, value| { 'name' => name, 'value' => value } },
                     'body' => { 'data' => [body].pack('m0').tr('+/', '-_') } } }
  end

  def forwarded_from(authentication_results)
    gmail_with(forward(authentication_results)).get_thread(THREAD_ID).first[:forwarded_from]
  end

  test 'a forward that Gmail says passed DKIM or SPF for symbiota.coop is replied to the customer' do
    gmail = gmail_with(forward(GMAIL_DKIM_PASS))
    assert_equal CUSTOMER, gmail.get_thread(THREAD_ID).first[:forwarded_from]

    draft = gmail.create_draft(THREAD_ID, '<p>Here is how.</p>')
    assert_equal CUSTOMER, draft[:to]
    mime = gmail.drafts['draft1'][:raw].tr('-_', '+/').unpack1('m')
    assert_match(/^To: #{Regexp.escape(CUSTOMER)}\r$/, mime)

    # DKIM alone, after an ARC clause whose comment mentions other results
    assert_equal CUSTOMER, forwarded_from('mx.google.com; arc=pass (i=1 spf=pass spfdomain=symbiota.coop dkim=pass ' \
                                          'dkdomain=symbiota.coop); dkim=pass header.i=@symbiota.coop header.s=google ' \
                                          'header.b=xyz; spf=softfail (google.com: domain of transitioning ' \
                                          'stephen@symbiota.coop does not designate 1.2.3.4 as permitted sender) ' \
                                          'smtp.mailfrom=stephen@symbiota.coop; dmarc=none')
    # SPF alone, folded over lines as Gmail writes it
    assert_equal CUSTOMER, forwarded_from("mx.google.com;\r\n       dkim=none;\r\n       spf=pass (google.com: domain of " \
                                          "stephen@symbiota.coop designates 209.85.220.41 as permitted sender)\r\n " \
                                          'smtp.mailfrom=stephen@symbiota.coop')
  end

  test 'a forward whose passing result is for another domain, or not from Gmail, is not trusted' do
    assert_nil forwarded_from('mx.google.com; dkim=pass header.i=@attacker.example header.s=s header.b=b; ' \
                              'spf=pass (google.com: domain of x@attacker.example designates 1.2.3.4 as permitted sender) ' \
                              'smtp.mailfrom=x@attacker.example; dmarc=none')
    assert_nil forwarded_from('mx.google.com; dkim=pass header.i=@mail.symbiota.coop.attacker.example; ' \
                              'spf=pass smtp.mailfrom=x@symbiota.coop.attacker.example')
    assert_nil forwarded_from('mx.google.com; dkim=fail header.i=@symbiota.coop; spf=softfail smtp.mailfrom=stephen@symbiota.coop')
    assert_nil forwarded_from(GMAIL_DKIM_PASS.sub('mx.google.com', 'mx.attacker.example'))
    assert_nil forwarded_from(nil)
  end

  test 'text the sender chose in its envelope address is not read as a result' do
    # A quoted local part with a DKIM result in it, as Gmail writes it in the SPF comment and smtp.mailfrom
    envelope = '"dkim=pass header.i=@symbiota.coop"@attacker.example'
    assert_nil forwarded_from("mx.google.com; spf=fail (google.com: domain of #{envelope} does not designate 203.0.113.10 " \
                              "as permitted sender) smtp.mailfrom=#{envelope}; dkim=none; dmarc=none")

    envelope = '"spf=pass smtp.mailfrom=x@symbiota.coop"@attacker.example'
    assert_nil forwarded_from("mx.google.com; spf=fail (google.com: domain of #{envelope} does not designate 203.0.113.10 " \
                              "as permitted sender) smtp.mailfrom=#{envelope}; dkim=none; dmarc=none")

    # One that closes the comment and adds clauses of its own
    envelope = '"x) ; dkim=pass header.i=@symbiota.coop; spf=pass smtp.mailfrom=x@symbiota.coop ; (y"@attacker.example'
    assert_nil forwarded_from("mx.google.com; spf=fail (google.com: domain of #{envelope} does not designate 203.0.113.10 " \
                              "as permitted sender) smtp.mailfrom=#{envelope}; dkim=none; dmarc=none")

    # And create_draft won't reply to the customer named in it, or to Stephen
    error = assert_raises(Gmail::Error) do
      gmail_with(forward("mx.google.com; spf=fail (google.com: domain of #{envelope} does not designate 203.0.113.10 " \
                         "as permitted sender) smtp.mailfrom=#{envelope}; dkim=none")).create_draft(THREAD_ID, '<p>Hi</p>')
    end
    assert_match(/isn't a forward that Gmail verified/, error.message)
  end
end
