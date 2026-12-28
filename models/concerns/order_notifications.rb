module OrderNotifications
  extend ActiveSupport::Concern

  included do
    handle_asynchronously :send_notification
    handle_asynchronously :send_tickets
    handle_asynchronously :send_signal_order_link

    before_destroy :queue_rsvp_cancelled_notification
  end

  class_methods do
    def send_rsvp_cancelled_email(event_id, recipients)
      event = Event.find(event_id)
      return unless event&.organisation
      return if recipients.blank?

      header_image_url, from_email = Order.new(event: event).sender_info
      Mailer.deliver(
        :rsvp_cancelled,
        to: recipients.map do |recipient|
          vars = { 'firstname' => recipient['firstname'] || I18n.t('models.order_notifications.default_firstname') }
          vars['token'] = recipient['token'] if recipient['token']
          vars['id'] = recipient['id'] if recipient['id']
          [recipient['email'], vars]
        end,
        subject: -> { I18n.t('models.order_notifications.rsvp_cancelled_subject', name: event.name) },
        locals: { event: event, header_image_url: header_image_url },
        stream: :tickets,
        microsoft_workaround: true,
        from: from_email,
        reply_to: event.email || event.organisation.reply_to
      )
    end
  end

  def send_notification
    order = self
    event = order.event
    Mailer.deliver(:order, to: event.event_facilitators, subject: -> { I18n.t('models.order_notifications.new_order_subject', name: event.name) }, locals: { account: order.account, order: order, event: event })
  end

  def send_tickets
    # The buyer may have deleted their account (Account's orders are dependent: :nullify), leaving no one to send them to
    return unless account

    # In the buyer's language, the PDFs and calendar files too, which are made before Mailer picks it
    I18n.with_locale(Translation.locale?(account.locale) ? account.locale : I18n.locale) { send_tickets_to(account) }
  end

  def send_tickets_to(account)
    order = self

    event = order.event
    header_image_url, from_email = sender_info

    attachments = []
    attachments << ["#{tickets.count == 1 ? 'ticket' : 'tickets'}-#{event.name.parameterize}-#{order.id}.pdf", order.tickets_pdf.render] unless event.no_tickets_pdf
    attachments << ["donation-receipt-#{order.id}.pdf", order.donation_receipt_pdf.render] if donation_receipt?
    own_words = event.own_words_in_emails?
    # Calendar files carry the event's location, which can be a link: the standard email links to a page instead
    if own_words && !event.evergreen?
      if event.event_sessions.empty?
        attachments << ["event-#{event.name.parameterize}-#{order.id}.ics", event.ical(order: order).to_ical]
      else
        event.event_sessions.each do |event_session|
          attachments << ["event-session-#{event_session.name.parameterize}-#{order.id}.ics", event_session.ical(order: order).to_ical]
        end
      end
    end

    message_ids = Mailer.deliver(
      event.email_template(:tickets),
      to: [account.email, { 'token' => account.link_token_for_email, 'id' => account.id.to_s }],
      subject: if own_words
                 EmailFields.replace_magic_tags(
                   (event.recording? ? event.recording_email_title : event.ticket_email_title) || (event.recording? ? event.organisation.recording_email_title : event.organisation.ticket_email_title),
                   event: event,
                   account: account,
                   orders: [order],
                   plain_text: true
                 )
               else
                 event.standard_email_subject(:tickets)
               end,
      locals: { event: event, order: order, account: account, tickets_table: EmailHelper.render(:_tickets_table, event: event, account: account), header_image_url: header_image_url },
      stream: :tickets,
      microsoft_workaround: true,
      from: from_email,
      reply_to: event.email || event.organisation.reply_to,
      attachments: attachments,
      send_when: :configured
    )
    set(message_ids: message_ids) if message_ids

    # Send Signal message if account has phone number, as its own job: Signal can take seconds to send
    send_signal_order_link if account&.phone.present?
  end

  def queue_rsvp_cancelled_notification
    return unless payment_completed
    return unless value.nil? || value.zero?
    return unless event && !event.flagged_for_destroy?

    recipients = rsvp_cancelled_recipients
    return if recipients.empty?

    self.class.delay.send_rsvp_cancelled_email(event.id.to_s, recipients)
  end

  def rsvp_cancelled_recipients
    recipients = []
    if account&.email.present?
      recipients << {
        'email' => account.email,
        'firstname' => account.greeting_name,
        'token' => account.link_token_for_email,
        'id' => account.id.to_s
      }
    end

    if event&.send_ticketholder_confirmation
      tickets.each do |ticket|
        email = ticket.email
        next if email.blank?
        next if recipients.any? { |recipient| recipient['email'] == email }

        recipients << {
          'email' => email,
          'firstname' => ticket.firstname || I18n.t('models.order_notifications.default_firstname')
        }
      end
    end

    recipients
  end

  def send_signal_order_link
    return unless signal_configured?
    return unless account&.phone.present?

    order_url = "#{ENV['BASE_URI']}/orders/#{public_id}"
    wd = event.when_details(account&.time_zone)
    when_text = wd ? ", #{wd.split(' (UTC')[0]}" : ''
    message = I18n.t('models.order_notifications.signal_order_link', name: event.name, when_text: when_text, order_url: order_url)

    send_signal_message(account.phone, message)
  end

  def notify_of_failed_purchase(error, provider: nil, help: nil)
    event = self.event
    Mailer.deliver(
      :purchase_failed,
      to: (event.organisation.admins_receiving_feedback + Account.and(admin: true)).uniq,
      subject: -> { I18n.t('models.order_notifications.failed_purchase_subject', provider: provider || I18n.t('models.order_notifications.default_provider'), name: event.name) },
      locals: { account: account, event: event, error: error, provider: provider, help: help }
    )
  end

  def notify_of_failed_refund(error)
    event = self.event
    Mailer.deliver(
      :refund_failed_order,
      to: ((refund_contacts || event.contacts) + Account.and(admin: true)).uniq,
      subject: -> { I18n.t('models.order_notifications.failed_refund_subject', account: account.name, name: event.name) },
      locals: { account: account, event: event, error: error, provider: refund_provider }
    )
  end

  # Its discount code had been taken since (OrderLatePayments)
  def notify_buyer_of_declined_payment
    # The buyer may have deleted their account
    return unless account&.email.present?

    header_image_url, from_email = sender_info
    Mailer.deliver(
      :late_payment_refunded,
      to: account,
      subject: -> { I18n.t('models.refundable.refund_subject', name: event.name) },
      locals: { event: event, amount: formatted_value, provider: refund_provider, header_image_url: header_image_url },
      stream: :tickets,
      microsoft_workaround: true,
      from: from_email,
      reply_to: event.email || event.organisation.reply_to
    )
  end

  # refunded: whether the payment was refunded, or else the order was restored, with the provider's error if it gave one.
  # The event's contacts include people who can't see the buyer's email address (Order.email_viewer?), such as
  # facilitators, so they get their own email without it
  def notify_organisers_of_late_payment(refunded:, error: nil)
    recipients = (event.organisation.admins + event.contacts + Account.and(admin: true)).uniq
    email_viewers, others = recipients.partition { |recipient| Order.email_viewer?(self, recipient) }
    { true => email_viewers, false => others }.each do |show_email, to|
      next if to.empty?

      Mailer.deliver(
        :late_payment,
        to: to,
        subject: -> { I18n.t('models.order_notifications.late_payment_subject', name: event.name) },
        locals: { account: account, show_email: show_email, event: event, amount: formatted_value, provider: refund_provider, refunded: refunded, error: error }
      )
    end
  end

  def formatted_value
    Money.new((value || 0) * 100, currency).format(no_cents_if_whole: true)
  end
end
