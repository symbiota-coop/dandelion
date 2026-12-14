require_relative '../test_config'
require_relative '../../script/gmail_mcp'

# The Gmail MCP server of the user query replies workflow (script/gmail_mcp.rb): the customer a forwarded email came
# from, as get_thread reports them and as create_draft addresses its reply. Gmail's API is faked in memory
class IntegrationsGmailMcpTest < ActiveSupport::TestCase
  THREAD_ID = 'thread-1'.freeze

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

  # Stephen's forward from Gmail::FORWARDER of a customer's email, with the From the forward quotes
  def forward(from)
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
          { 'name' => 'Authentication-Results', 'value' => 'mx.google.com; dkim=pass header.i=@symbiota.coop header.s=google' }
        ],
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
      'From: "Jo, the organiser" <jo@example.test>' => 'Jo the organiser <jo@example.test>'
    }.each do |from, customer|
      gmail = FakeGmail.new([forward(from)])
      assert_equal customer, gmail.get_thread(THREAD_ID).last[:forwarded_from], from
      assert_equal customer, drafted_to(gmail), from
    end
  end

  test 'a forwarded email whose From is not exactly one address gets no draft' do
    ['From: Jo <jo@example.test>, Sam <sam@example.test>', 'From: Jo <jo@example.test> <sam@example.test>',
     'From: Jo <jo@example.test>sam@example.test', 'From: jo@example.test sam@example.test', 'From: Jo <jo at example.test>',
     'From: Jo <"jo neil"@example.test>'].each do |from|
      gmail = FakeGmail.new([forward(from)])
      assert_nil gmail.get_thread(THREAD_ID).last[:forwarded_from], from
      error = assert_raises(Gmail::Error, from) { gmail.create_draft(THREAD_ID, '<p>Yes.</p>') }
      assert_match(/Couldn't read a single address/, error.message)
      assert_empty gmail.drafts, from
    end
  end
end
