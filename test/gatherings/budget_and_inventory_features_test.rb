require_relative '../test_config'

# A gathering's budget and inventory, used in the browser as its admin or a member would. Who may change them is in
# budget_test.rb
class GatheringBudgetAndInventoryFeaturesTest < ActiveSupport::TestCase
  include Capybara::DSL

  test 'listing an expense and marking it reimbursed' do
    create_gathering(privacy: 'open')
    sign_in(@account)
    visit gathering_path('/budget')
    click_link 'List expense'
    within('#add-spend') do
      fill_in 'Item', with: 'Vegetables'
      fill_in 'Cost', with: '30'
      click_button 'Create spend'
    end
    assert page.has_content? 'Vegetables'
    spend = @gathering.spends.find_by(item: 'Vegetables')

    check "spend-#{spend.id}-reimbursed"
    assert page.has_checked_field? "spend-#{spend.id}-reimbursed"
    assert spend.reload.reimbursed
  end

  test 'listing an item, and choosing who brings it' do
    covers_route 'POST /g/:slug/inventory_items/new'
    create_gathering(privacy: 'open')
    member = create_gathering_member
    sign_in(@account)
    visit gathering_path('/inventory')
    click_link 'List item'
    within('#add-inventory-item') do
      fill_in 'Item name', with: 'Tent'
      click_button 'Create inventory item'
    end
    assert page.has_content? 'Tent'
    item = @gathering.inventory_items.find_by(name: 'Tent')

    # Named by its aria-label
    find("select[aria-label='Responsible']").select 'Member Person'
    assert page.has_css? "select[aria-label='Responsible'] option[selected]", text: 'Member Person'
    assert_equal member.id, item.reload.responsible_id
  end

  test 'editing and deleting an expense' do
    covers_route 'POST /g/:slug/spends/:id/destroy'
    create_gathering(privacy: 'open')
    @gathering.spends.create!(item: 'Vegetables', amount: 30, team: @gathering.teams.first, account: @account)
    sign_in(@account)
    visit gathering_path('/budget')
    click_link 'Vegetables'
    within('#modal') do
      fill_in 'Item', with: 'Fruit and vegetables'
      click_button 'Update spend'
    end
    assert page.has_link? 'Fruit and vegetables'

    click_link 'Fruit and vegetables'
    within('#modal') { click_link_and_confirm 'Delete' }
    assert page.has_link? 'List expense'
    assert page.has_no_content? 'Fruit and vegetables'
    assert_equal 0, @gathering.spends.count
  end

  test 'editing and deleting an item' do
    covers_route 'POST /g/:slug/inventory_items/:id/destroy'
    create_gathering(privacy: 'open')
    @gathering.inventory_items.create!(name: 'Tent', team: @gathering.teams.first, account: @account)
    sign_in(@account)
    visit gathering_path('/inventory')
    click_link 'Tent'
    within('#modal') do
      fill_in 'Item name', with: 'Big tent'
      click_button 'Update inventory item'
    end
    assert page.has_link? 'Big tent'

    click_link 'Big tent'
    within('#modal') { click_link_and_confirm 'Delete' }
    assert page.has_link? 'List item'
    assert page.has_no_content? 'Big tent'
    assert_equal 0, @gathering.inventory_items.count
  end
end
