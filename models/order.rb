class Order
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include PaymentCompletable
  include Currencies

  include Mongoid::Paranoia

  %w[OrderNotFound Restored].each do |error_class|
    const_set(error_class, Class.new(StandardError))
  end

  # How long an unpaid order holds its tickets before the hourly cleanup deletes it (tasks/errands.rake)
  UNPAID_HOLD = 1.hour

  include OrderFields
  include PublicToken
  include OrderPaymentMethods
  include OrderNotifications
  include OrderAccounting
  include OrderLatePayments
  include Refundable
  include SignalMessaging

  belongs_to_without_parent_validation :event, optional: true
  belongs_to_without_parent_validation :account, class_name: 'Account', inverse_of: :orders, optional: true
  belongs_to_without_parent_validation :revenue_sharer, class_name: 'Account', inverse_of: :orders_as_revenue_sharer, optional: true
  belongs_to_without_parent_validation :referrer, polymorphic: true, optional: true
  belongs_to_without_parent_validation :discount_code, optional: true

  has_many :stripe_charges

  has_many :tickets, dependent: :destroy
  has_many :donations, dependent: :destroy

  has_many :notifications, as: :notifiable, dependent: :destroy

  def self.protected_attributes
    %w[payment_completed completing_at completed_at declined_at refund_tracked token]
  end

  before_validation do
    self.discount_code = nil if discount_code && !discount_code.applies_to?(event)
    self.discount_code = nil if discount_code&.exhausted?(excluding: self)
    self.percentage_discount = discount_code.percentage_discount if discount_code && discount_code.percentage_discount
    if !percentage_discount && (monthly_donor_discount = event.monthly_donor_discount(account))
      self.percentage_discount_monthly_donor = monthly_donor_discount
    end
    self.application_fee_amount = application_fee_amount.ceil(2) if application_fee_amount && application_fee_amount.to_s.split('.').last.length >= 3
  end

  after_create do
    if opt_in_organisation
      event.organisation_and_cohosts.each do |organisation|
        organisationship = organisation.organisationships.find_or_create_by(account: account)
        organisationship.set_unsubscribed!(false)
      end
      if event.activity && event.activity.privacy == 'open'
        activityship = event.activity.activityships.find_or_create_by(account: account)
        activityship.set(unsubscribed: false)
      end
      if event.local_group
        local_groupship = event.local_group.local_groupships.find_or_create_by(account: account)
        local_groupship.set(unsubscribed: false)
      end
    end
  end

  after_save do
    event.clear_cache if event
  end
  after_destroy do
    event.clear_cache if event
  end

  # Who an event link's ref names: a person by username, or an organisation as o/ and its slug, as in its URL. The o/ tells
  # them apart, as an organisation's slug can also be someone's username. Older links name them by id
  def self.referrer_from(ref)
    ref = ref.to_s.strip.downcase
    ref.start_with?('o/') ? Organisation.find_by_slug_or_id(slug: ref.delete_prefix('o/')) : Account.find_by_slug_or_id(slug: ref)
  end

  # The ref that names a referrer
  def self.ref_to(referrer)
    referrer.is_a?(Organisation) ? "o/#{referrer.slug}" : referrer.username
  end

  def self.referrer_types
    %w[Account Organisation]
  end

  # The unpaid order matching criteria, or else a deleted one: a payment can arrive after its unpaid order was removed,
  # and completing it restores the order
  def self.find_incomplete_including_deleted(criteria)
    incomplete.find_by(criteria) || deleted.incomplete.find_by(criteria)
  end

  # Unpaid orders past their hold, deleted by the hourly errands (tasks/errands.rake) to free their places
  def self.destroy_expired_holds
    incomplete.and(:created_at.lt => UNPAID_HOLD.ago).destroy_all
  end

  def self.referred_by(referrer)
    self.and(referrer_type: referrer.class.to_s, referrer_id: referrer.id)
  end

  def self.with_answers
    self.and(:answers.ne => nil)
  end

  def self.discounted
    self.and(:id.in => self.and(:percentage_discount.ne => nil).pluck(:id) + self.and(:percentage_discount_monthly_donor.ne => nil).pluck(:id))
  end

  def self.email_viewer?(order, account, event_email_viewer: nil, event_admin: nil)
    account && order && (
      event_email_viewer ||
        (event_email_viewer.nil? && Event.email_viewer?(order.event, account)) ||
        (order.opt_in_facilitator && (event_admin || (event_admin.nil? && Event.admin?(order.event, account))))
    )
  end

  def api_hash(viewer)
    email_visible = Order.email_viewer?(self, viewer)
    {
      id: id.to_s,
      name: account ? account.name : '',
      firstname: account ? account.firstname : '',
      lastname: account ? account.lastname : '',
      email: email_visible && account ? account.email : '',
      value: value,
      currency: currency,
      opt_in_organisation: opt_in_organisation,
      opt_in_facilitator: opt_in_facilitator,
      hear_about: hear_about,
      via: via,
      answers: answers,
      event_id: event_id&.to_s,
      event_name: event&.name,
      event_slug: event&.slug,
      event_url: event ? event.url : nil,
      event_start_time: event&.start_time&.iso8601,
      completed_at: completed_at&.iso8601,
      created_at: created_at.iso8601
    }
  end

  def circle
    account
  end

  def payment_provider
    EventPaymentMethod.for_record(self)&.provider_name
  end

  def payment_completed!
    set(payment_completed: true, completed_at: Time.now)
    tickets.update_all(payment_completed: true)
    donations.update_all(payment_completed: true)
    tickets.each(&:payment_completed!)
    event.clear_cache if event
  end

  def restore_with_tickets
    tickets.deleted.each(&:restore)
    donations.deleted.each(&:restore)
    restore
    set(restored: true)
  end

  # An admin's choice (the deleted orders list), so its discount code isn't checked. An unpaid order is claimed as a
  # payment arriving for it would claim it, so it isn't restored while that payment is being refunded, or once it has
  # been. Whether it was restored
  def restore_and_complete
    return false unless complete? || claim_completion

    restore_and_complete_claimed
  end

  # An admin's way out of a claim whose process died (late_payment_state is :interrupted), once they've checked that
  # the payment wasn't refunded. Not if it's :maybe_refunded. Whether it was restored
  def recover_and_complete
    # Taking the claim over renews it, so two admins at once can't both have it
    return false unless claim_completion(
      completing_at: { '$lt' => OrderLatePayments::INTERRUPTED_AFTER.ago },
      '$or' => [{ declined_at: nil }, { refund_tracked: true }]
    )

    restore_and_complete_claimed
  end

  def complete_and_send_tickets
    payment_completed!
    update_destination_payment
    send_tickets
    create_order_notification
    # Quantity formulas count only paid tickets, and payment_completed! marks them paid without Ticket's callbacks. Last,
    # so the tickets have been sent whatever happens here
    event.refresh_sold_out_cache_and_notify_waitlist if event&.ticket_types&.any?(&:quantity_formula)
  end

  def complete_or_restore(error_context: {})
    # Atomically claim the order so concurrent callers (webhook, return URL, poll) only complete it once.
    # If the process dies after this claim, completing_at stays set and retries are blocked, until an admin recovers the
    # order (recover_and_complete).
    return unless claim_completion

    restoring = deleted?
    return if restoring && !restore_for_late_payment

    complete_and_send_tickets
  rescue StandardError => e
    release_completion_claim
    # Other bookings held the event or code too long to check it: raised, so the provider sends its webhook again
    raise if !restoring || e.is_a?(RecordLock::Busy)

    ErrorReporting.capture_exception(e, context: error_context)
  end

  # Whether this process now has the unpaid order to complete, restore or refund, and no other does
  def claim_completion(criteria = { completing_at: nil, declined_at: nil })
    Order.collection.find_one_and_update(
      { _id: id, payment_completed: { '$ne' => true } }.merge(criteria),
      { '$set' => { completing_at: Time.now } }
    ).present?
  end
  private :claim_completion

  # After an error, so the order can be tried again. Not once its payment was turned down: it may have been refunded, so
  # the claim stays for an admin to look into
  def release_completion_claim
    Order.collection.update_one({ _id: id, declined_at: nil }, { '$unset' => { completing_at: true } })
  end
  private :release_completion_claim

  def restore_and_complete_claimed
    restore_with_tickets
    set(declined_at: nil) if declined_at
    complete_and_send_tickets
    true
  rescue StandardError
    release_completion_claim
    raise
  end
  private :restore_and_complete_claimed

  def description_elements(include_donations: true)
    d = []
    tickets.group_by { |ticket| [ticket.ticket_type_id, ticket.price] }.each do |(_ticket_type_id, price), group|
      ticket_type = group.first.ticket_type
      formatted_price = Money.new(price * 100, currency).format(no_cents_if_whole: true) if price
      d << "#{"#{ticket_type.name} " if ticket_type}#{formatted_price}x#{group.count}"
    end

    d << "#{percentage_discount}% discount" if percentage_discount
    d << "#{percentage_discount_monthly_donor}% discount" if percentage_discount_monthly_donor

    if include_donations
      donations.each do |donation|
        d << "#{Money.new(donation.amount * 100, currency).format(no_cents_if_whole: true)} donation #{'to Dandelion' if application_fee_paid_to_dandelion}"
      end
    end

    d << "#{Money.new(credit_applied * 100, currency).format(no_cents_if_whole: true)} credit applied" if credit_applied

    d << "#{Money.new(fixed_discount_applied * 100, currency).format(no_cents_if_whole: true)} discount" if fixed_discount_applied

    d
  end

  def description(include_donations: true)
    d = description_elements(include_donations: include_donations)
    text = event.organisation.use_event_slugs_in_order_descriptions ? "#{event.slug}, " : "#{event.name}, "
    text + "#{event.when_details(account&.time_zone)}#{" at #{event.location}" if event.location != 'Online'}#{": #{d.join(', ')}" unless d.empty?}"
  end

  def update_destination_payment
    return unless application_fee_amount
    return if application_fee_paid_to_dandelion?

    begin
      org_opts = StripeOpts.call(api_key: event.organisation.stripe_sk)
      pi = Stripe::PaymentIntent.retrieve(payment_intent, org_opts)
      transfer = Stripe::Transfer.retrieve(pi.charges.first.transfer, org_opts)

      sharer_opts = StripeOpts.call(api_key: JSON.parse(event.revenue_sharer_organisationship.stripe_connect_json)['access_token'])
      destination_payment = Stripe::Charge.retrieve(transfer.destination_payment, sharer_opts)
      Stripe::Charge.update(destination_payment.id, {
                              description: "#{account.name}: #{description}",
                              metadata: metadata
                            }, sharer_opts)
    rescue Stripe::InvalidRequestError => e
      ErrorReporting.capture_exception(e) unless e.message.include?('No such charge') || e.message.include?('No such transfer')
    rescue StandardError => e
      ErrorReporting.capture_exception(e)
    end
  end

  # A refund takes seconds (Stripe's about 3), so the worker makes it: deleting an event refunds its orders one after
  # another, which kept the page waiting for half a minute with 8 of them. Orders and events are soft-deleted, so the
  # job can still load both. The prevent flags are only in memory, so they're checked here, before the job is queued.
  # So are the event's contacts, who are emailed if the refund fails: deleting an event hard-deletes its facilitations,
  # which come after its orders in the event's associations, so they're still there when its orders are destroyed
  after_destroy :refund_later
  def refund_later
    return if prevent_refund || event&.prevent_order_refunds
    return unless refund_due?

    Order.delay.refund_destroyed(id.to_s, event.contacts.map { |contact| contact.id.to_s })
  end

  # contact_ids is nil for jobs queued before it was passed
  def self.refund_destroyed(order_id, contact_ids = nil)
    Event.unscoped do
      order = Order.unscoped.find(order_id)
      return unless order
      order.refund_contacts = Account.and(:id.in => contact_ids).to_a if contact_ids
      order.refund
    end
  end

  def refund
    return unless refund_due?

    refund_payment(refund_application_fee: application_fee_amount && application_fee_amount > 0)
  end

  def refund_due?
    event && event.organisation && value && value.positive? && payment_completed && refundable?
  end

  def tickets_pdf
    order = self
    unit = 2.83466666667 # units / mm
    cm = 10 * unit
    width = 21 * cm
    margin = 1 * cm
    qr_size = width / 2.5
    logo_source = tickets_pdf_logo_source
    begin
      document = Prawn::Document.new(page_size: 'A4', margin: margin) do |pdf|
        order.tickets.each_with_index do |ticket, i|
          pdf.start_new_page unless i.zero?
          pdf.font "#{Padrino.root}/app/assets/fonts/PlusJakartaSans/ttf/PlusJakartaSans-Regular.ttf"
          pdf.image logo_source, width: width / 4, position: :center
          pdf.move_down 0.5 * cm
          pdf.text order.event.name, align: :center, size: 32
          pdf.move_down 0.5 * cm
          pdf.text order.event.when_details(order.account&.time_zone), align: :center, size: 14
          pdf.move_down 0.5 * cm
          pdf.indent((width / 2) - (qr_size / 2) - margin) do
            pdf.print_qr_code ticket.public_id, extent: qr_size
          end
          pdf.move_down 0.5 * cm
          pdf.text order.account.name, align: :center, size: 14
          if ticket.ticket_type
            pdf.move_down 0.5 * cm
            pdf.text "#{ticket.ticket_type.name}, #{Money.new((ticket.discounted_price || 0) * 100, ticket.currency).format(no_cents_if_whole: true)}", align: :center, size: 14
          end
          pdf.move_down 0.5 * cm
          pdf.text ticket.public_id, align: :center, size: 10
        end
      end
      document
    ensure
      logo_source.close if logo_source.respond_to?(:close) && !logo_source.closed?
    end
  end

  def donation_receipt?
    application_fee_paid_to_dandelion && donations.exists? && discounted_ticket_revenue.zero?
  end

  def donation_receipt_pdf
    order = self
    Prawn::Document.new(page_size: 'A4', margin: 56) do |pdf|
      pdf.font_families.update('PlusJakartaSans' => {
                                 normal: "#{Padrino.root}/app/assets/fonts/PlusJakartaSans/ttf/PlusJakartaSans-Regular.ttf",
                                 bold: "#{Padrino.root}/app/assets/fonts/PlusJakartaSans/ttf/PlusJakartaSans-Bold.ttf"
                               })
      pdf.font 'PlusJakartaSans'
      pdf.text 'Dandelion', size: 22, style: :bold
      pdf.text 'Symbiota Ltd', size: 10
      pdf.text '3rd Floor, 86-90 Paul Street, London EC2A 4NE, United Kingdom', size: 10
      pdf.text 'Company number 09603539 · dandelion.events', size: 10
      pdf.move_down 30
      pdf.text I18n.t('models.order.receipt_title'), size: 16, style: :bold
      pdf.move_down 6
      pdf.stroke_horizontal_rule
      pdf.move_down 16
      pdf.table([
                  [I18n.t('models.order.receipt_no'), order.id.to_s],
                  [I18n.t('models.order.receipt_date_of_payment'), I18n.l(order.created_at, format: '%-d %B %Y')],
                  [I18n.t('models.order.receipt_received_from'), "#{order.account.name}\n#{order.account.email}"],
                  [I18n.t('models.order.receipt_payment_reference'), order.payment_intent || order.id.to_s]
                ], cell_style: { borders: [], size: 10, padding: [3, 12, 3, 0] }, column_widths: [130]) { column(0).font_style = :bold }
      pdf.move_down 24
      rows = [[I18n.t('common.description'), I18n.t('models.order.receipt_amount')]]
      order.donations.each do |donation|
        rows << [I18n.t('models.order.receipt_donation_line', event_name: order.event.name, url: "#{order.event.url}"), Money.new(donation.amount * 100, order.currency).format]
      end
      rows << [I18n.t('models.order.receipt_total_received'), order.donation_revenue.format]
      pdf.table(rows, width: pdf.bounds.width, column_widths: { 1 => 100 }, cell_style: { size: 10, padding: 8, border_color: 'BBBBBB' }) do
        row(0).font_style = :bold
        row(0).background_color = 'EEEEEE'
        row(-1).font_style = :bold
        column(1).align = :right
      end
      pdf.bounding_box([0, 20], width: pdf.bounds.width) { pdf.text I18n.t('models.order.receipt_thank_you'), size: 10, align: :center, style: :bold }
    end
  end

  def tickets_pdf_logo_source
    default_logo = "#{Padrino.root}/app/assets/images/logos/black-on-transparent-trim.png"
    return default_logo unless event.organisation.send_ticket_emails_from_organisation && event.organisation.image

    event.organisation.image.file
  end

  def create_order_notification
    # A removed order restored after its buyer deleted their account has no one to say booked
    return unless account

    send_notification if event.send_order_notifications
    Notification.and(type: 'created_order').and(:notifiable_id.in => event.orders.and(account: account).pluck(:id)).destroy_all
    return unless account.publicly_visible? && event.live? && event.publicly_visible?

    notifications.create! circle: circle, type: 'created_order'
  end

  def self.generate_csv(account:, event: nil)
    orders = self
    CSV.generate do |csv|
      row = %w[name firstname lastname email event_name event_slug event_start_time event_end_time description value discounted_ticket_revenue donation_revenue currency opt_in_organisation opt_in_facilitator hear_about via created_at]
      event&.questions_a_from_orders&.each { |q| row << q }
      csv << row
      orders.each do |order|
        row = [
          order.account ? order.account.name : '',
          order.account ? order.account.firstname : '',
          order.account ? order.account.lastname : '',
          if email_viewer?(order, account)
            order.account ? order.account.email : ''
          else
            ''
          end,
          if event
            event.name
          else
            (order.event ? order.event.name : '')
          end,
          if event
            event.slug
          else
            (order.event ? order.event.slug : '')
          end,
          if event
            event.start_time
          else
            (order.event ? order.event.start_time : '')
          end,
          if event
            event.end_time
          else
            (order.event ? order.event.end_time : '')
          end,
          order.description_elements.join(', '),
          order.value,
          order.discounted_ticket_revenue,
          order.donation_revenue,
          order.currency,
          order.opt_in_organisation,
          order.opt_in_facilitator,
          order.hear_about,
          order.via,
          order.created_at.to_fs(:db_local)
        ]
        event&.questions_a_from_orders&.each { |q| row << order.answers.to_h[q] } if order.answers
        csv << row
      end
    end
  end
end
