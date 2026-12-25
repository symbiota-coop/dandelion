require_relative '../test_config'

# The forms people pay Dandelion with: donating (accounts/_pay on /donate) and an organisation contributing or saving a
# card for auto top-ups (organisations/_pay on its Contribute page), which share pay_form.js with a gathering's pay form
class PaymentsContributionFormsTest < ActiveSupport::TestCase
  include Capybara::DSL

  test 'someone signed in donates by card from the donate page, for the amount they fill in' do
    covers_route 'GET /donate'
    account = FactoryBot.create(:account, default_currency: 'GBP')
    sign_in(account)
    visit '/donate'
    fill_in 'amount', with: '7'

    record_stripe_redirect
    with_stubbed_stripe_session(session_id: 'cs_donation') do
      click_button 'Contribute via card'
      assert has_checkout_session?('cs_donation')
    end
    contribution = account.account_contributions.sole
    assert_equal [7, 'GBP', 'donate', 'cs_donation'], [contribution.amount, contribution.currency, contribution.source, contribution.session_id]
  end

  test 'an organisation admin contributes by card from its Contribute page, for the amount they fill in' do
    covers_route 'GET /o/:slug/contribute'
    create_organisation(currency: 'EUR')
    sign_in(@account)
    visit "/o/#{@organisation.slug}/contribute"
    fill_in 'amount', with: '12'

    record_stripe_redirect
    with_stubbed_stripe_session(session_id: 'cs_contribution') do
      click_button 'Contribute via card'
      assert has_checkout_session?('cs_contribution')
    end
    contribution = @organisation.organisation_contributions.sole
    assert_equal [12, 'EUR', 'cs_contribution'], [contribution.amount, contribution.currency, contribution.session_id]
  end

  test 'an organisation admin starts saving a card for auto top-ups from its Contribute page' do
    create_organisation
    sign_in(@account)
    visit "/o/#{@organisation.slug}/contribute"

    record_stripe_redirect
    with_stubbed_stripe_session(session_id: 'cs_setup') do
      click_link 'Save time by enabling auto top-ups'
      assert has_checkout_session?('cs_setup')
    end
    assert_empty @organisation.organisation_contributions
  end
end
