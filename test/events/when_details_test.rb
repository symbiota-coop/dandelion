require_relative '../test_config'

# When an event runs, as its page, ticket emails and reminders show it: the date on a line of its own, then the times
# under it. German and European Portuguese dates have a comma in them ("Di, 17. Feb. 2027"), so the date can't be split
# from the text at a comma
class EventWhenDetailsTest < ActiveSupport::TestCase
  include Capybara::DSL

  setup do
    start = Time.utc(Time.now.year + 1, 2, 17, 9)
    create_event(location: 'Online', start_time: start, end_time: start + 2.hours, prices: [0])
    @attendee = account_in('Europe/Berlin')
    @attendee.set(locale: 'de')
  end

  # The date and times as the attendee should see them, in Berlin, in locale
  def expected_parts(locale)
    start_time = @event.start_time.in_time_zone('Europe/Berlin')
    end_time = @event.end_time.in_time_zone('Europe/Berlin')
    I18n.with_locale(locale) do
      [start_time.to_date.to_s, "#{start_time.to_fs(:no_double_zeros)} – #{end_time.to_fs(:no_double_zeros)} CET (UTC +01:00)"]
    end
  end

  def free_ticket_for(account)
    order = @event.orders.create!(account: account, currency: 'GBP', value: 0, payment_completed: true)
    @event.tickets.create!(account: account, order: order, ticket_type: @event.ticket_types.first, payment_completed: true)
    order
  end

  test 'when_details_parts keeps a date with a comma in it whole' do
    %i[de pt-PT].each do |locale|
      date, times = expected_parts(locale)
      assert_includes date, ', ', "#{locale}'s date has a comma, or this tests nothing"

      parts = I18n.with_locale(locale) { @event.when_details_parts('Europe/Berlin') }
      assert_equal [date, times], parts
      assert_equal "#{date}, #{times}", I18n.with_locale(locale) { @event.when_details('Europe/Berlin') }
    end
  end

  test 'when_details_parts gives an event over several days its end date with the times' do
    @event.set(end_time: @event.start_time + 1.day)
    I18n.with_locale(:de) do
      start_time = @event.start_time.in_time_zone('Europe/Berlin')
      end_time = @event.end_time.in_time_zone('Europe/Berlin')
      assert_equal [start_time.to_date.to_s, "#{start_time.to_fs(:no_double_zeros)} – #{end_time.to_date}, #{end_time.to_fs(:no_double_zeros)}"],
                   @event.when_details_parts('Europe/Berlin', with_zone: false)
    end
  end

  test "the event page shows the whole date in the viewer's language, with the times under it" do
    date, times = expected_parts(:de)

    sign_in(@attendee)
    visit "/e/#{@event.slug}"
    assert page.has_css?('.event-details .text-body-secondary.small', exact_text: times)
    cell = find('.event-details .text-body-secondary.small').find(:xpath, '..')
    assert_equal "#{date} #{times}", cell.text.squish
  end

  test "a ticket email shows the whole date in the buyer's language, with the times under it" do
    date, times = expected_parts(:de)
    @organisation.set(show_details_table_in_ticket_emails: true)
    order = free_ticket_for(@attendee)

    email = recorded_email { order.send_tickets_without_delay }
    assert_equal [@attendee.email], email.recipients
    times_line = Nokogiri::HTML(email.html).at_css('.event-details .text-body-secondary')
    assert_equal times, times_line.text.squish
    assert_equal "#{date} #{times}", times_line.parent.text.squish
  end

  test "a reminder gives each attendee the whole date in their own language, with the times apart" do
    english_attendee = account_in('Europe/Berlin')
    free_ticket_for(@attendee)
    free_ticket_for(english_attendee)
    @event.set(reminder_hours_before: 24)

    emails = recorded_emails { @event.send_reminders_without_delay(:all) }
    variables = emails.map(&:variables).reduce({}, :merge)
    assert_equal expected_parts(:de), variables[@attendee.email].values_at('when_parts_0', 'when_parts_1')
    assert_equal expected_parts(:en), variables[english_attendee.email].values_at('when_parts_0', 'when_parts_1')
  end

  test 'a star reminder gives the date in the starrer\'s language, with the times apart' do
    @event.event_stars.create!(account: @attendee)

    emails = recorded_emails { @event.send_star_reminders_without_delay(:all) }
    variables = emails.map(&:variables).reduce({}, :merge)
    assert_equal expected_parts(:de), variables[@attendee.email].values_at('when_parts_0', 'when_parts_1')
  end
end
