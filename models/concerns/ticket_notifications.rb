module TicketNotifications
  extend ActiveSupport::Concern

  included do
    handle_asynchronously :send_ticket
  end

  def send_ticket
    ticket = self
    account = if email
                Account.new(name: ticket.name)
              else
                # The buyer may have deleted their account (Account's tickets are dependent: :nullify), leaving no one to
                # send the ticket to
                return unless ticket.account

                ticket.account
              end
    order = event.orders.new
    order.tickets = [ticket]
    order.account = account

    header_image_url, from_email = sender_info

    own_words = event.own_words_in_emails?

    attachments = []
    attachments << ["ticket-#{event.name.parameterize}-#{order.id}.pdf", order.tickets_pdf.render] unless event.no_tickets_pdf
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

    Mailer.deliver(
      event.email_template(:tickets),
      to: email || [account.email, { 'token' => account.link_token_for_email, 'id' => account.id.to_s }],
      subject: lambda {
        next event.standard_email_subject(:tickets) unless own_words

        EmailFields.replace_magic_tags(
          event.ticket_email_title || I18n.t('models.ticket_notifications.default_subject', name: event.name),
          event: event,
          account: account,
          orders: [order],
          plain_text: true
        )
      },
      locals: { event: event, order: order, ticket: ticket, account: account, tickets_table: EmailHelper.render(:_tickets_table, event: event, account: account), header_image_url: header_image_url },
      stream: :tickets,
      microsoft_workaround: true,
      from: from_email,
      reply_to: event.email || event.organisation.reply_to,
      attachments: attachments
    )
  end

  def notify_of_failed_refund(error)
    event = self.event
    Mailer.deliver(
      :refund_failed_ticket,
      to: (event.contacts + Account.and(admin: true)).uniq,
      subject: -> { I18n.t('models.ticket_notifications.failed_refund_subject', account: account.name, name: event.name) },
      locals: { account: account, event: event, error: error, provider: refund_provider }
    )
  end

  def send_resale_notification_to_previous_ticketholder(previous_account, requires_manual_refund: false, gocardless_instalment: false)
    Mailer.deliver(
      :ticket_resale_previous_ticketholder,
      to: previous_account,
      subject: -> { I18n.t('models.ticket_notifications.resold_subject', name: event.name) },
      locals: { event: event, requires_manual_refund: requires_manual_refund, gocardless_instalment: gocardless_instalment }
    )
  end

  def send_resale_notification_to_organiser(previous_account, requires_manual_refund: false, gocardless_instalment: false, refund_amount: nil, order_total: nil, currency: nil)
    event = self.event
    Mailer.deliver(
      :ticket_resale,
      to: requires_manual_refund ? (event.contacts + Account.and(admin: true)).uniq : event.event_facilitators,
      subject: lambda {
        key = requires_manual_refund ? 'models.ticket_notifications.resale_refund_required_subject' : 'models.ticket_notifications.resale_subject'
        I18n.t(key, account: account.name, name: event.name)
      },
      locals: {
        account: account,
        event: event,
        previous_account: previous_account,
        requires_manual_refund: requires_manual_refund,
        gocardless_instalment: gocardless_instalment,
        refund_amount: refund_amount,
        order_total: order_total,
        currency: currency
      }
    )
  end

  def send_email_update_notification
    return unless account && email

    Mailer.deliver(
      :ticket_email_update,
      to: event.event_facilitators,
      subject: -> { I18n.t('models.ticket_notifications.email_update_subject', account: account.name, name: event.name) },
      locals: { account: account, event: event, ticket: self }
    )
  end
end
