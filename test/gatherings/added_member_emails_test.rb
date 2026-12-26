require_relative '../test_config'
require_relative '../helpers/gatherings_helpers'

# What new members of a gathering are emailed: the gathering's own welcome email, in its admins' words, only if they asked
# to join and have confirmed their address, and otherwise a fixed email, with the welcome message on the gathering's page
class GatheringAddedMemberEmailsTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include GatheringsHelpers

  WELCOME = '<p>Hi %recipient.firstname%, welcome to [gathering_name]</p><p><a href="https://example.com/x">Our own link</a></p><p>[sign_in_details]</p>'.freeze

  def add_member(email)
    post gathering_path('/add_member'), email: email
  end

  def joining_emails
    emails_sent_by_jobs(:send_email, on: 'Membership')
  end

  test "someone added by email is told who by and to what, without the gathering's own words or links" do
    covers 'gatherings/added-members-get-fixed-email@3b3c11'
    covers_route 'POST /g/:slug/add_member'
    create_gathering(welcome_email: WELCOME, name: 'Prize at www.example.com/win')
    @account.set(name: 'Ada Adder')
    member = FactoryBot.create(:account, has_signed_in: true)
    member.set(email_confirmed: true)
    Delayed::Job.delete_all
    sign_in_with_rack(@account)
    add_member('stranger@example.net')
    add_member(member.email)

    emails = joining_emails
    assert_equal ['stranger@example.net', member.email], emails.flat_map(&:recipients)
    emails.each do |email|
      assert_equal "You've been added to a gathering on Dandelion", email.subject_line
      assert_includes email.html, 'Ada Adder added you to the gathering'
      refute_includes email.html, 'Our own link'
      refute_includes email.html, 'example.com/x'
      # Its name is shown, broken up so email apps don't link it
      assert_includes email.html.delete("\u200C").gsub('&zwnj;', ''), 'www.example.com/win'
      refute_includes email.html, 'www.example.com'
      assert_includes email.html, '%recipient.token%'
    end
  end

  test 'removing and adding someone again only emails them so many times' do
    create_gathering
    sign_in_with_rack(@account)
    Delayed::Job.delete_all
    limit = RecipientLimit::LIMITS[:added_to_gathering][:limit]
    sent = (limit + 2).times.sum do
      add_member('stranger@example.net')
      membership = membership_of(Account.find_by(email: 'stranger@example.net'))
      assert membership
      joining_emails.length.tap { post gathering_path("/memberships/#{membership.id}/remove") }
    end
    assert_equal limit, sent
  end

  test "someone who joins gets the gathering's welcome email only with their address confirmed" do
    covers 'gatherings/welcome-email-to-confirmed@1a5169'
    create_gathering(privacy: 'open', welcome_email: WELCOME)
    Delayed::Job.delete_all
    confirmed = FactoryBot.create(:account)
    confirmed.set(email_confirmed: true)
    @gathering.memberships.create!(account: confirmed)
    email = joining_emails.first
    assert_equal [confirmed.email], email.recipients
    assert_includes email.html, 'https://example.com/x'

    unconfirmed = create_gathering_member
    email = joining_emails.first
    assert_equal [unconfirmed.email], email.recipients
    assert_equal "You've joined a gathering on Dandelion", email.subject_line
    refute_includes email.html, 'https://example.com/x'
  end

  test "someone added sees the welcome message on the gathering's page until they choose what they share" do
    covers 'gatherings/welcome-message-on-page@bcff43'
    create_gathering(welcome_email: WELCOME, name: 'Summer Camp')
    member = FactoryBot.create(:account, name: 'Mia Member')
    membership = @gathering.memberships.create!(account: member, added_by: @account)
    run_jobs(:send_email, on: 'Membership')

    sign_in(member)
    visit gathering_path
    assert page.has_content?('Hi Mia, welcome to Summer Camp')
    assert page.has_link?('Our own link', href: 'https://example.com/x')
    assert page.has_no_content?('[sign_in_details]')

    membership.reload.set(sharing_chosen_at: Time.now)
    visit gathering_path
    assert page.has_content?('What you share')
    assert page.has_no_content?('welcome to Summer Camp')
  end

  test "a gathering with the default welcome email shows no message on its page, in any language" do
    Translation::LOCALES.each_key do |locale|
      refute Gathering.new(welcome_email: I18n.t('models.gathering.welcome_email_default', locale: locale)).custom_welcome_email?, locale
    end
    assert Gathering.new(welcome_email: WELCOME).custom_welcome_email?
  end
end
