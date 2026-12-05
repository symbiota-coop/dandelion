require_relative 'test_config'
require_relative 'helpers/comments_helpers'

# The unsubscribe links in emails. A GET can be sent with the viewer's session by another site's link or an <img> on any
# page, so each link asks, and only the button, a POST, unsubscribes. Mail scanners open links before their recipients
# do, so the links in gathering, team and post emails carry a token that only unsubscribes, and opening one uses
# nothing up
class UnsubscribeLinksTest < ActiveSupport::TestCase
  include Capybara::DSL
  include Rack::Test::Methods
  include CommentsHelpers

  def link_with_token(path, account)
    account.set(email_confirmed: true)
    account.generate_link_token!
    "#{path}?link_token=#{account.link_token}"
  end

  # The event's discussion, which @attendee is subscribed to
  def discussion
    create_event(prices: [0])
    @attendee = FactoryBot.create(:account)
    @event.tickets.create!(account: @attendee, ticket_type: @event.ticket_types.first, payment_completed: true)
    @event.discussion_post!(@attendee).subscriptions.create!(account: @attendee)
  end

  def subscribed_to_discussion?
    @event.discussion_post.subscriptions.and(account: @attendee).exists?
  end

  # @teamship of @member in @team, subscribed to @post's emails
  def team_member
    team_thread
    @teamship = @team.teamships.find_by(account: @member) || @team.teamships.create!(account: @member, gathering: @gathering)
    @post.subscriptions.find_or_create_by!(account: @member)
  end

  # The path of @member's link in a comment email in @post (team_member), with their variables filled in
  def comment_email_link(text)
    @member.set(has_signed_in: true)
    email = @comment_email ||= recorded_email { @post.comments.create!(account: @account, body: 'Any news?').send_comment_without_delay }
    variables = email.variables.fetch(@member.email)
    href = Nokogiri::HTML(email.html).css('a').find { |a| a.text.squish == text }['href']
    href.gsub(/%recipient\.(\w+)%/) { variables.fetch(::Regexp.last_match(1)) }.delete_prefix(ENV.fetch('BASE_URI'))
  end

  # Makes @gathering secret, with @member's contribution and a timetable and rota, which only its members may see
  def members_only_details
    @gathering.set(privacy: 'secret', listed: false)
    @gathering.memberships.find_by(account: @member).set(paid: 37, requested_contribution: 85)
    @gathering.timetables.create!(name: 'Hidden Timetable', account: @account)
    @gathering.rotas.create!(name: 'Hidden Rota', account: @account)
  end

  # A page for someone here by the link alone shows none of members_only_details, nor the gathering's nav
  def assert_no_members_only_details
    assert page.has_no_css?('#gathering-nav')
    assert page.has_no_css?('.contribution-label')
    ['£37', '£85', 'Hidden Timetable', 'Hidden Rota'].each { |text| refute_includes page.html, text }
  end

  # A mail scanner opens the link in a browser of its own before the recipient does, and leaves without pressing anything
  def opened_by_mail_scanner(path, question)
    Capybara.using_session(:mail_scanner) do
      visit path
      assert page.has_content?(question)
      assert_no_members_only_details
    end
  end

  test "a gathering email's unsubscribe link still works for its recipient after a mail scanner opens it" do
    team_member
    members_only_details
    membership = @gathering.memberships.find_by(account: @member)
    path = comment_email_link('Unsubscribe from this gathering')
    refute_includes path, 'link_token'

    opened_by_mail_scanner(path, "Stop emails from #{@gathering.name} to #{@member.email}?")
    assert_equal false, membership.reload.unsubscribed

    visit path
    assert page.has_content?("Stop emails from #{@gathering.name} to #{@member.email}?")
    assert_no_members_only_details
    click_on 'Unsubscribe'
    assert page.has_content?("#{@member.email} won't receive emails from #{@gathering.name}")
    assert_equal true, membership.reload.unsubscribed
  end

  test "a team email's unsubscribe link still works for its recipient after a mail scanner opens it" do
    team_member
    members_only_details
    path = comment_email_link('Unsubscribe from this team')

    opened_by_mail_scanner(path, "Stop emails about #{@team.name} to #{@member.email}?")
    assert_equal false, @teamship.reload.unsubscribed

    visit path
    assert page.has_content?("Stop emails about #{@team.name} to #{@member.email}?")
    assert_no_members_only_details
    click_on 'Unsubscribe'
    assert page.has_content?("OK! You won't receive emails about #{@team.name}")
    assert_equal true, @teamship.reload.unsubscribed
    assert_nil @post.subscriptions.find_by(account: @member)
  end

  test "a post email's unsubscribe link still works for its recipient after a mail scanner opens it" do
    team_member
    path = comment_email_link('Unsubscribe from this post')

    opened_by_mail_scanner(path, "Stop emails to #{@member.email} about replies to this post?")
    assert @post.subscriptions.find_by(account: @member)

    visit path
    assert page.has_content?("Stop emails to #{@member.email} about replies to this post?")
    click_on 'Unsubscribe'
    assert page.has_content?('You unsubscribed from the post')
    assert_nil @post.subscriptions.find_by(account: @member)
  end

  test "a gathering notification's unsubscribe link still works for its recipient after a mail scanner opens it" do
    team_member
    members_only_details
    membership = @gathering.memberships.find_by(account: @member)
    notification = @gathering.notifications_as_circle.create!(notifiable: @team, type: 'created_team')
    email = recorded_email { notification.send_email_without_delay }
    variables = email.variables.fetch(@member.email)
    path = Nokogiri::HTML(email.html).at_css('.footer a')['href'].gsub(/%recipient\.(\w+)%/) { variables.fetch(::Regexp.last_match(1)) }.delete_prefix(ENV.fetch('BASE_URI'))

    opened_by_mail_scanner(path, "Stop emails from #{@gathering.name} to #{@member.email}?")
    assert_equal false, membership.reload.unsubscribed

    visit path
    click_on 'Unsubscribe'
    assert page.has_content?("#{@member.email} won't receive emails from #{@gathering.name}")
    assert_equal true, membership.reload.unsubscribed
  end

  test "the link in older discussion emails asks, and its button unsubscribes" do
    covers_route 'GET /e/:slug/unsubscribe_discussion', 'POST /e/:slug/unsubscribe_discussion'
    discussion
    visit link_with_token("/e/#{@event.slug}/unsubscribe_discussion", @attendee)
    assert page.has_content?("Stop emails about the discussion of #{@event.name}?")
    assert subscribed_to_discussion?
    click_on 'Unsubscribe'
    assert page.has_content?("You unsubscribed from the discussion of #{@event.name}")
    refute subscribed_to_discussion?
  end

  test "a locked event's old discussion link doesn't describe the event to someone who isn't its admin, and still unsubscribes" do
    discussion
    @event.set(locked: true)
    @event.set(location: 'The Secret Barn, Somewhere')
    visit link_with_token("/e/#{@event.slug}/unsubscribe_discussion", @attendee)
    assert page.has_content?('Stop emails about this discussion?')
    assert page.has_no_content?(@event.name)
    refute_includes page.html, 'The Secret Barn'
    refute_includes page.html, 'application/ld+json'
    click_on 'Unsubscribe'
    assert page.has_current_path?('/')
    assert page.has_content?('You unsubscribed from the discussion')
    assert page.has_no_content?("discussion of #{@event.name}")
    refute subscribed_to_discussion?
  end

  test "a post's unsubscribe link asks, and its button unsubscribes" do
    covers_route 'GET /posts/:id/unsubscribe'
    team_member
    visit link_with_token("/posts/#{@post.id}/unsubscribe", @member)
    assert page.has_content?("Stop emails to #{@member.email} about replies to this post?")
    assert @post.subscriptions.find_by(account: @member)
    click_on 'Unsubscribe'
    assert page.has_content?('You unsubscribed from the post')
    assert_nil @post.subscriptions.find_by(account: @member)
  end

  test "a gathering's unsubscribe link asks, and its button unsubscribes" do
    covers_route 'GET /g/:slug/unsubscribe'
    team_member
    members_only_details
    membership = @gathering.memberships.find_by(account: @member)
    visit link_with_token(gathering_path('/unsubscribe'), @member)
    assert page.has_content?("Stop emails from #{@gathering.name} to #{@member.email}?")
    assert page.has_css?('#gathering-nav'), "the gathering's nav"
    assert page.has_css?('#gathering-nav .contribution-label', text: '£37/£85'), 'their own contribution'
    assert_equal false, membership.reload.unsubscribed
    click_on 'Unsubscribe'
    assert page.has_current_path?('/accounts/subscriptions')
    assert_equal true, membership.reload.unsubscribed
  end

  test "a member signed in who opens another member's gathering or team unsubscribe link sees their own nav, and unsubscribes the link's recipient" do
    team_member
    members_only_details
    other = create_gathering_member(name: 'Other Member')
    other_membership = @gathering.memberships.find_by(account: other)
    other_membership.set(paid: 12, requested_contribution: 20)
    membership = @gathering.memberships.find_by(account: @member)
    path = comment_email_link('Unsubscribe from this gathering')
    team_path = comment_email_link('Unsubscribe from this team')
    sign_in(other)

    visit path
    assert page.has_content?("Stop emails from #{@gathering.name} to #{@member.email}?")
    assert page.has_css?('#gathering-nav .contribution-label', text: '£12/£20'), 'their own contribution'
    refute_includes page.html, '£37'
    refute_includes page.html, '£85'
    click_on 'Unsubscribe'
    assert page.has_content?("#{@member.email} won't receive emails from #{@gathering.name}")
    assert_equal true, membership.reload.unsubscribed
    assert_equal false, other_membership.reload.unsubscribed

    visit team_path
    assert page.has_content?("Stop emails about #{@team.name} to #{@member.email}?")
    assert page.has_css?('#gathering-nav .contribution-label', text: '£12/£20'), 'their own contribution'
    refute_includes page.html, '£37'
  end

  test "a team's unsubscribe link asks, and its button unsubscribes" do
    covers_route 'GET /g/:slug/teamships/:id/unsubscribe'
    team_member
    visit link_with_token(gathering_path("/teams/#{@team.id}/unsubscribe"), @member)
    assert page.has_content?("Stop emails about #{@team.name} to #{@member.email}?")
    assert page.has_css?('#gathering-nav'), "the gathering's nav"
    assert_equal false, @teamship.reload.unsubscribed
    click_on 'Unsubscribe'
    assert page.has_content?("OK! You won't receive emails about #{@team.name}")
    assert_equal true, @teamship.reload.unsubscribed
    assert_nil @post.subscriptions.find_by(account: @member)
  end

  test 'an unsubscribe token unsubscribes only its own account, from only what it was made for' do
    team_member
    membership = @gathering.memberships.find_by(account: @member)
    token = @member.unsubscribe_token_for(@gathering)
    other_gathering = FactoryBot.create(:gathering, account: @account)
    other_membership = other_gathering.memberships.create!(account: @member)
    other_member = create_gathering_member(name: 'Other Member')
    other_teamship = @team.teamships.find_by(account: other_member) || @team.teamships.create!(account: other_member, gathering: @gathering)

    assert_equal @member, Account.from_unsubscribe_token(@gathering, token)
    assert_nil Account.from_unsubscribe_token(other_gathering, token)
    assert_nil Account.from_unsubscribe_token(@gathering, "#{token}x")
    assert_nil Account.from_unsubscribe_token(@gathering, TokenVerifier.generate("Team:#{@gathering.id}:#{@member.id}", purpose: :unsubscribe))
    assert_nil Account.from_unsubscribe_token(@gathering, TokenVerifier.generate("Gathering:#{@gathering.id}:#{@member.id}"))

    # Another gathering's
    post "/g/#{other_gathering.slug}/unsubscribe", token: token
    assert_equal 'http://example.org/accounts/sign_in', last_response.location
    assert_equal false, other_membership.reload.unsubscribed
    # Another member's teamship, with the member's own team token
    post gathering_path("/teamships/#{other_teamship.id}/unsubscribe"), token: @member.unsubscribe_token_for(@team)
    assert_equal 'http://example.org/accounts/sign_in', last_response.location
    assert_equal false, other_teamship.reload.unsubscribed
    # A post token for the gathering
    post gathering_path('/unsubscribe'), token: @member.unsubscribe_token_for(@post)
    assert_equal 'http://example.org/accounts/sign_in', last_response.location
    assert_equal false, membership.reload.unsubscribed

    # Its own, by the token alone
    post gathering_path('/unsubscribe'), token: token
    assert_equal 'http://example.org/', last_response.location
    assert_equal true, membership.reload.unsubscribed
    assert_equal false, other_membership.reload.unsubscribed
    post gathering_path("/teamships/#{@teamship.id}/unsubscribe"), token: @member.unsubscribe_token_for(@team)
    assert_equal true, @teamship.reload.unsubscribed
    assert_equal false, other_teamship.reload.unsubscribed
  end

  # As an <img src> on another page would: signed in already, with no token in the URL
  test 'a GET of an unsubscribe URL changes nothing' do
    discussion
    team_member
    membership = @gathering.memberships.find_by(account: @member)
    subscription = @post.subscriptions.find_by(account: @member)

    sign_in_with_rack(@attendee)
    get "/e/#{@event.slug}/unsubscribe_discussion"
    assert_equal 200, last_response.status
    assert subscribed_to_discussion?

    sign_in_with_rack(@member)
    [gathering_path('/unsubscribe'), gathering_path("/teamships/#{@teamship.id}/unsubscribe"), "/posts/#{@post.id}/unsubscribe"].each do |path|
      get path
      assert_equal 200, last_response.status, path
    end
    get "/subscriptions/#{subscription.id}/unsubscribe" # only the pagelet's POST, which is all that links to it
    assert_equal 405, last_response.status
    assert_equal false, membership.reload.unsubscribed
    assert_equal false, @teamship.reload.unsubscribed
    assert Subscription.find(subscription.id)

    # The same unsubscribe, as a POST, does unsubscribe
    post gathering_path('/unsubscribe')
    assert_equal true, membership.reload.unsubscribed
  end
end
