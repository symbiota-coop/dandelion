require_relative '../test_config'
require_relative '../helpers/stripe_connect_helpers'

# The page people land on from Stripe, which says their account is being connected and posts Stripe's code
class PaymentsStripeConnectingTest < ActiveSupport::TestCase
  include Capybara::DSL
  include StripeConnectHelpers

  test 'an organisation admin back from Stripe is connected by the connecting page' do
    covers_route 'GET /organisations/stripe_connect', 'POST /organisations/stripe_connect'
    create_organisation(stripe_pk: nil, stripe_sk: nil)
    sign_in(@account)

    codes = stub_stripe_oauth do
      visit "/organisations/stripe_connect?#{{ state: oauth_state(@organisation, @account), code: 'ac_code' }.to_query}"
      assert page.has_content?('Connected!')
    end

    assert_equal ['ac_code'], codes
    assert_equal 'acct_new', @organisation.reload.stripe_user_id
    assert page.has_current_path?("/o/#{@organisation.slug}/edit", ignore_query: true)
  end

  test 'a member back from Stripe is connected by the connecting page' do
    covers_route 'GET /o/:slug/stripe_connect'
    create_organisation
    member = FactoryBot.create(:account)
    sign_in(member)

    codes = stub_stripe_oauth do
      visit "/o/#{@organisation.slug}/stripe_connect?#{{ state: oauth_state(@organisation, member, personal: true), code: 'ac_code' }.to_query}"
      assert page.has_content?("Connected to #{@organisation.name}!")
    end

    assert_equal ['ac_code'], codes
    assert member.organisationships.find_by(organisation: @organisation).stripe_connect_json
  end
end
