require_relative 'test_config'

# When someone's notifications count as viewed, taking the unread dot off the notifications dropdown
class NotificationsViewedTest < ActiveSupport::TestCase
  include Capybara::DSL

  def assert_dropdown_loaded
    assert page.has_css?('#notifications .notification-list', visible: :all)
  end

  test 'visiting the signed in homepage counts as viewing the notifications' do
    covers_route 'GET /'
    account = FactoryBot.create(:account)
    sign_in(account)
    assert_dropdown_loaded

    # A notification since they last looked, once the dropdown's minute-long cache has expired
    account.notifications_as_notifiable.create! circle: account, type: 'updated_profile'
    Fragment.destroy_all
    assert_predicate account.reload, :unread_notifications?

    visit '/events'
    assert_dropdown_loaded
    assert page.has_css?('#notifications-a.with-label', visible: :all)

    visit '/'
    assert_dropdown_loaded
    assert page.has_no_css?('#notifications-a.with-label', visible: :all)
    assert_equal false, account.reload.unread_notifications?

    visit '/events'
    assert_dropdown_loaded
    assert page.has_no_css?('#notifications-a.with-label', visible: :all)
  end
end
