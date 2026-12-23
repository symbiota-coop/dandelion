require_relative '../test_config'
require_relative '../../script/gmail_mcp'

# The Gmail MCP server of the user query replies workflow (script/gmail_mcp.rb): the customer a forwarded email came
# from, as get_thread reports them and as create_draft addresses its reply, only when Gmail's own Authentication-Results
# say the forward came from Gmail::FORWARDER's domain. Gmail's API is faked in memory
class IntegrationsGmailMcpTest < ActiveSupport::TestCase
  THREAD_ID = 'thread-1'.freeze
  CUSTOMER = 'From: Jo <jo@example.test>'.freeze
  GMAIL_DKIM_PASS = 'mx.google.com; dkim=pass header.i=@symbiota.coop header.s=google header.b=AbC+/123; ' \
                    'spf=pass (google.com: domain of stephen@symbiota.coop designates 209.85.220.41 as permitted sender) ' \
                    'smtp.mailfrom=stephen@symbiota.coop; dmarc=pass (p=NONE sp=NONE dis=NONE) header.from=symbiota.coop'.freeze

  # Gmail's API as the server calls it: one thread, and the drafts created in it
  class FakeGmail < Gmail
    attr_reader :drafts

    def initialize(messages)
      super(client_id: 'id', client_secret: 'secret', refresh_token: 'token')
      @messages = messages
      @drafts = {}
    end

    private

    def request(method, path, params: {}, body: nil) # rubocop:disable Lint/UnusedMethodArgument -- the fake answers by path alone, as Gmail would for these params
      case [method, path]
      in [:get, "threads/#{THREAD_ID}"] then { 'messages' => @messages + @drafts.values }
      in [:post, 'drafts']
        id = "draft-#{@drafts.size + 1}"
        @drafts[id] = { 'id' => "m-#{id}", 'threadId' => body[:message][:threadId], 'labelIds' => ['DRAFT'], 'raw' => body[:message][:raw] }
        { 'id' => id }
      in [:get, %r{\Adrafts/(.+)\z}] then { 'message' => @drafts.fetch(Regexp.last_match(1)) }
      end
    end
  end

  def b64(text) = [text].pack('m0').tr('+/', '-_')

  # Stephen's forward from Gmail::FORWARDER of a customer's email, with the From the forward quotes and the topmost
  # Authentication-Results
  def forward(from, authentication_results = GMAIL_DKIM_PASS)
    text = <<~TEXT
      Could you reply to this one?

      ---------- Forwarded message ---------
      #{from}
      Date: Mon, 7 Dec 2026 at 10:00
      Subject: Tickets for Saturday
      To: <stephen@symbiota.coop>

      Hi, can I still get two tickets for Saturday?
    TEXT
    {
      'id' => 'm-1', 'threadId' => THREAD_ID, 'labelIds' => ['INBOX'],
      'payload' => {
        'mimeType' => 'text/plain',
        'headers' => [
          { 'name' => 'From', 'value' => "Stephen Reid <#{Gmail::FORWARDER}>" },
          { 'name' => 'Subject', 'value' => 'Fwd: Tickets for Saturday' },
          { 'name' => 'Message-ID', 'value' => '<forward-1@mail.gmail.com>' },
          ({ 'name' => 'Authentication-Results', 'value' => authentication_results } if authentication_results)
        ].compact,
        'body' => { 'data' => b64(text) }
      }
    }
  end

  def draft_header(gmail, name)
    raw = gmail.drafts.values.last['raw'].tr('-_', '+/').unpack1('m')
    raw[/^#{name}: (.*?)\r$/, 1]
  end

  def drafted_to(gmail)
    gmail.create_draft(THREAD_ID, '<p>Yes, there are tickets left.</p>')
    draft_header(gmail, 'To')
  end

  test 'a forwarded email is answered at its whole address, apostrophes, asterisks and plus signs and all' do
    {
      "From: Jo O'Neil <jo.o'neil@example.test>" => "Jo O'Neil <jo.o'neil@example.test>",
      'From: Help Desk <help*desk@example.test>' => 'Help Desk <help*desk@example.test>',
      'From: Sam <sam+events@example.test>' => 'Sam <sam+events@example.test>',
      "From: o'neil@example.test" => "o'neil@example.test",
      'From: "Jo, the organiser" <jo@example.test>' => 'Jo the organiser <jo@example.test>',
      'From: "Jo, sam@example.test; Team: \\"Events\\"" <jo@example.test>' => 'Jo samexample.test Team Events <jo@example.test>',
      'From: Neil, Jo <jo@example.test>' => 'Neil Jo <jo@example.test>',
      'From: Jo (Acme) <jo@example.test>' => 'Jo (Acme) <jo@example.test>'
    }.each do |from, customer|
      gmail = FakeGmail.new([forward(from)])
      message = gmail.get_thread(THREAD_ID).last
      assert_equal customer, message[:forwarded_from], from
      refute message.key?(:forward_problem), from
      assert_equal customer, drafted_to(gmail), from
    end
  end

  test 'a forwarded email whose From is not exactly one address gets no draft' do
    ['From: Jo <jo@example.test>, Sam <sam@example.test>', 'From: Jo <jo@example.test> <sam@example.test>',
     'From: Jo <jo@example.test>sam@example.test', 'From: jo@example.test sam@example.test', 'From: Jo <jo at example.test>',
     'From: Jo <"jo neil"@example.test>', 'From: jo@example.test, Sam <sam@example.test>',
     'From: jo@example.test <sam@example.test>', 'From: Jo; Sam <sam@example.test>', 'From: Team: Sam <sam@example.test>',
     'From: "Jo" sam@example.test, <sam@example.test>', 'From: "Jo <sam@example.test>', 'From: Jo\\ <sam@example.test>'].each do |from|
      gmail = FakeGmail.new([forward(from)])
      message = gmail.get_thread(THREAD_ID).last
      assert_nil message[:forwarded_from], from
      assert_match(/Couldn't read a single address/, message[:forward_problem], from)
      error = assert_raises(Gmail::Error, from) { gmail.create_draft(THREAD_ID, '<p>Yes.</p>') }
      assert_match(/Couldn't read a single address/, error.message)
      assert_empty gmail.drafts, from
    end
  end

  def forwarded_from(authentication_results)
    FakeGmail.new([forward(CUSTOMER, authentication_results)]).get_thread(THREAD_ID).last[:forwarded_from]
  end

  test 'a forward Gmail did not verify says so, rather than that its From could not be read' do
    gmail = FakeGmail.new([forward(CUSTOMER, 'mx.google.com; dkim=fail header.i=@symbiota.coop')])
    message = gmail.get_thread(THREAD_ID).last
    assert_nil message[:forwarded_from]
    assert_match(/isn't a forward that Gmail verified/, message[:forward_problem])
    error = assert_raises(Gmail::Error) { gmail.create_draft(THREAD_ID, '<p>Yes.</p>') }
    assert_equal message[:forward_problem], error.message
    assert_empty gmail.drafts
  end

  test 'a message whose From lists another mailbox before symbiota.coop is not read as its forward' do
    message = forward(CUSTOMER)
    assert_equal 'Jo <jo@example.test>', FakeGmail.new([message]).get_thread(THREAD_ID).last[:forwarded_from]

    from = "attacker@example.test, Stephen Reid <#{Gmail::FORWARDER}>"
    message.dig('payload', 'headers').find { |h| h['name'] == 'From' }['value'] = from
    gmail = FakeGmail.new([message])
    assert_nil gmail.get_thread(THREAD_ID).last[:forwarded_from]
    # Answered as any other email, at its own From, rather than at the customer it quotes
    assert_equal from, drafted_to(gmail)
  end

  test 'a forward Gmail says passed DKIM for symbiota.coop is answered' do
    assert_equal 'Jo <jo@example.test>', forwarded_from(GMAIL_DKIM_PASS)
    # After an ARC clause whose comment mentions other results, with SPF failing
    assert_equal 'Jo <jo@example.test>',
                 forwarded_from('mx.google.com; arc=pass (i=1 spf=pass spfdomain=symbiota.coop dkim=pass dkdomain=symbiota.coop); ' \
                                'dkim=pass header.i=@symbiota.coop header.s=google header.b=xyz; spf=softfail (google.com: domain ' \
                                'of transitioning stephen@symbiota.coop does not designate 1.2.3.4 as permitted sender) ' \
                                'smtp.mailfrom=stephen@symbiota.coop; dmarc=none')
    # With the signature quoted, as Gmail writes one holding a + or /, folded over lines
    assert_equal 'Jo <jo@example.test>',
                 forwarded_from("mx.google.com;\r\n       dkim=pass header.i=@symbiota.coop header.s=google header.b=\"AbC+/123\";\r\n " \
                                '      arc=pass (i=1); spf=pass (google.com: domain of stephen@symbiota.coop designates ' \
                                '209.85.220.41 as permitted sender) smtp.mailfrom=stephen@symbiota.coop')
  end

  test 'a forward that passed SPF but not DKIM for symbiota.coop is not trusted' do
    # Signed with Google Workspace's default key, as before symbiota.coop had a DKIM key of its own
    assert_nil forwarded_from('mx.google.com; dkim=pass header.i=@symbiota-coop.20260707.gappssmtp.com header.s=20260707 ' \
                              'header.b="AbC+/123"; arc=pass (i=1); spf=pass (google.com: domain of stephen@symbiota.coop ' \
                              'designates 209.85.220.41 as permitted sender) smtp.mailfrom=stephen@symbiota.coop')
    assert_nil forwarded_from("mx.google.com;\r\n       dkim=none;\r\n       spf=pass (google.com: domain of " \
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

  test 'text the sender chose in a quoted envelope address is not read as a result' do
    spf_fail = lambda do |envelope|
      "mx.google.com; spf=fail (google.com: domain of #{envelope} does not designate 203.0.113.10 as permitted sender) " \
        "smtp.mailfrom=#{envelope}; dkim=none; dmarc=none"
    end
    ['"dkim=pass header.i=@symbiota.coop"@attacker.example',
     '"spf=pass smtp.mailfrom=x@symbiota.coop"@attacker.example',
     '"x) ; dkim=pass header.i=@symbiota.coop; spf=pass smtp.mailfrom=x@symbiota.coop ; (y"@attacker.example',
     '"x\\" dkim=pass header.i=@symbiota.coop"@attacker.example'].each do |envelope|
      assert_nil forwarded_from(spf_fail.(envelope)), envelope
    end

    gmail = FakeGmail.new([forward(CUSTOMER, spf_fail.('"dkim=pass header.i=@symbiota.coop"@attacker.example'))])
    error = assert_raises(Gmail::Error) { gmail.create_draft(THREAD_ID, '<p>Yes.</p>') }
    assert_match(/isn't a forward that Gmail verified/, error.message)
    assert_empty gmail.drafts
  end
end
