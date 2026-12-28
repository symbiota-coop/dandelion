Dandelion::App.controller do
  get '/o/:slug/orders', provides: %i[html csv] do
    @organisation = organisation_from_params
    organisation_admins_only!
    @from = params[:from] ? parse_date(params[:from]) : nil
    @to = params[:to] ? parse_date(params[:to]) : nil
    @orders = @organisation.orders.includes(:account, :event, :revenue_sharer, :discount_code)
    @orders = @orders.deleted if params[:deleted]
    @orders = @orders.and(:account_id.in => Account.search(params[:q], child_scope: @orders, regex_search: true, emails: true).pluck(:id)) if params[:q]
    @orders = @orders.and(:created_at.gte => @from) if @from
    @orders = @orders.and(:created_at.lt => @to + 1) if @to
    @orders = @orders.referred_by(Order.referrer_from(params[:ref]) || not_found) if params[:ref]
    case content_type
    when :html
      erb :'organisations/orders'
    when :csv
      @orders.generate_csv(account: current_account)
    end
  end

  get '/e/:slug/orders', provides: %i[html csv pdf] do
    @event = event_from_params(Event.unscoped)
    event_admins_only!
    @orders = @event.orders.includes(:account, :revenue_sharer, :discount_code)
    @orders =  @orders.discounted if params[:discounted]
    @orders =  @orders.deleted if params[:deleted]
    @orders =  @orders.complete if params[:complete]
    @orders =  @orders.incomplete if params[:incomplete]
    @orders = @orders.and(:account_id.in => Account.search(params[:q], child_scope: @orders, regex_search: true, emails: event_email_viewer?).pluck(:id)) if params[:q]

    case content_type
    when :html
      if request.xhr?
        partial :'events/orders_table', locals: { orders: @orders, show_emails: event_email_viewer? }
      else
        erb :'events/orders'
      end
    when :csv
      @orders.generate_csv(account: current_account, event: @event)
    when :pdf
      @orders = @orders.sort_by { |order| order.account&.name || '' }
      Prawn::Document.new do |pdf|
        pdf.font "#{Padrino.root}/app/assets/fonts/PlusJakartaSans/ttf/PlusJakartaSans-Regular.ttf"
        pdf.font_size 10
        pdf.table([%w[name email value currency created_at]] +
            @orders.map do |order|
              [
                order.account ? order.account.name_transliterated : '',
                if order_email_viewer?(order)
                  order.account ? order.account.email : ''
                else
                  ''
                end,
                order.value,
                order.currency,
                order.created_at.to_fs(:db_local)
              ]
            end)
      end.render
    end
  end

  get '/e/:slug/tickets', provides: %i[html csv pdf] do
    @event = event_from_params(Event.unscoped)
    event_admins_only!
    @tickets = event_tickets_from_params(:account, :ticket_type, :order)
    case content_type
    when :html
      if request.xhr?
        partial :'events/tickets_table', locals: { tickets: @tickets }
      else
        erb :'events/tickets'
      end
    when :csv
      CSV.generate do |csv|
        csv << %w[name firstname lastname email ordered_for_name ordered_for_email ticket_type price currency created_at checked_in_at]
        @tickets.each do |ticket|
          csv << [
            ticket.account ? ticket.account.name : '',
            ticket.account ? ticket.account.firstname : '',
            ticket.account ? ticket.account.lastname : '',
            ticket.account && ticket_email_viewer?(ticket) ? ticket.account.email : '',
            ticket.name,
            ticket_email_viewer?(ticket) ? ticket.email : '',
            ticket.ticket_type&.name,
            ticket.discounted_price,
            ticket.currency,
            ticket.created_at.to_fs(:db_local),
            ticket.checked_in_at ? ticket.checked_in_at.to_fs(:db_local) : ''
          ]
        end
      end
    when :pdf
      @tickets = @tickets.sort_by { |ticket| ticket.account ? ticket.account.name : '' }
      Prawn::Document.new(page_layout: :landscape) do |pdf|
        pdf.font "#{Padrino.root}/app/assets/fonts/PlusJakartaSans/ttf/PlusJakartaSans-Regular.ttf"
        pdf.font_size 8
        pdf.table([%w[name email ordered_for_name ordered_for_email ticket_type price currency created_at checked_in_at]] +
            @tickets.map do |ticket|
              [
                ticket.account ? ticket.account.name_transliterated : '',
                ticket.account && ticket_email_viewer?(ticket) ? ticket.account.email : '',
                (I18n.transliterate(ticket.name) if ticket.name),
                ticket_email_viewer?(ticket) ? ticket.email : '',
                ticket.ticket_type&.name,
                ticket.discounted_price,
                ticket.currency,
                ticket.created_at.to_fs(:db_local),
                ticket.checked_in_at ? ticket.checked_in_at.to_fs(:db_local) : ''
              ]
            end)
      end.render
    end
  end

  post '/orders/:id/send_tickets' do
    @order = Order.find(params[:id]) || not_found
    @event = @order.event
    event_emailers_only!
    if @order.account
      if RecipientLimit.allow?(:ticket_from_organiser, @order.account.email)
        @order.send_tickets
        flash[:notice] = t('controllers.orders_admin.tickets_resent')
      else
        flash[:error] = t('helpers.events_helper.tickets_withheld', email: @order.account.email)
      end
    else
      flash[:notice] = t('controllers.orders_admin.order_buyer_deleted')
    end
    redirect back
  end

  get '/orders/:id/transfer' do
    @order = Order.find(params[:id]) || not_found
    @event = @order.event
    event_admins_only!
    erb :'events/transfer_order'
  end

  post '/orders/:id/transfer' do
    @order = Order.find(params[:id]) || not_found
    @event = @order.event
    @organisation = @event.organisation
    event_emailers_only!
    # The form sends no event when there's none to offer
    not_found unless (new_event_id = params.dig(:order, :event_id)).present?
    new_event = @event.organisation.events.find(new_event_id) || not_found
    halt 403 unless event_emailer?(new_event) # it emails the tickets
    @order.set(transferred: true)
    @order.set(event_id: new_event.id)
    @order.tickets.each do |ticket|
      ticket.set(transferred: true)
      ticket.set(event_id: new_event.id)
      ticket.set(ticket_type: nil)
    end
    @order.donations.each do |donation|
      donation.set(transferred: true)
      donation.set(event_id: new_event.id)
    end
    @order.send_tickets
    # set bypasses Ticket callbacks, so refresh both events' sold-out caches explicitly
    @event.refresh_sold_out_cache_and_notify_waitlist
    new_event.refresh_sold_out_cache_and_notify_waitlist
    flash[:notice] = t('controllers.orders_admin.transferred')
    redirect "#{@event.path}/orders"
  end

  post '/e/:slug/orders/clear_answers' do
    @event = event_from_params
    event_admins_only!
    @event.orders.unscoped.update_all(answers: nil)
    redirect back
  end

  post '/e/:slug/orders/:order_id/refund_and_destroy' do
    @event = event_from_params
    event_admins_only!
    order = @event.orders.find(params[:order_id]) || not_found
    order.destroy # queues order.refund (Order#refund_later)
    redirect back
  end

  post '/e/:slug/orders/:order_id/destroy' do
    @event = event_from_params
    event_admins_only!
    order = @event.orders.find(params[:order_id]) || not_found
    order.prevent_refund = true
    order.destroy
    redirect back
  end

  post '/e/:slug/orders/:order_id/restore_and_complete' do
    @event = event_from_params
    event_emailers_only!
    order = @event.orders.deleted.find(params[:order_id]) || not_found
    flash[:error] = t('controllers.orders_admin.not_restored') unless order.restore_and_complete
    redirect back
  end

  # For an order whose late payment was interrupted while it was being processed (Order#late_payment_state)
  post '/e/:slug/orders/:order_id/recover_and_complete' do
    @event = event_from_params
    event_emailers_only!
    order = @event.orders.deleted.find(params[:order_id]) || not_found
    flash[:error] = t('controllers.orders_admin.not_restored') unless order.recover_and_complete
    redirect back
  end

  post '/e/:slug/tickets/:ticket_id/restore' do
    @event = event_from_params
    event_admins_only!
    (@event.tickets.deleted.find(params[:ticket_id]) || not_found).restore
    redirect back
  end

  # The host can stop a ticketholder getting the feedback email sent to all attendees, e.g. if they're ill and won't come
  post '/e/:slug/tickets/:ticket_id/skip_feedback_request' do
    @event = event_from_params
    event_admins_only!
    ticket = @event.tickets.find(params[:ticket_id]) || not_found
    ticket.set(skip_feedback_request: params[:skip] == '1')
    redirect back
  end

  post '/tickets/:id/send_ticket' do
    @ticket = Ticket.find(params[:id]) || not_found
    @event = @ticket.event
    event_emailers_only!
    if @ticket.email || @ticket.account
      flash[:notice] = t('controllers.orders_admin.ticket_resent') if send_ticket_within_limit(@ticket)
    else
      flash[:notice] = t('controllers.orders_admin.ticket_buyer_deleted')
    end
    redirect back
  end

  # What a ticket's email says in full, for a ticket sent without an order of its holder's to show (tickets_standard)
  get '/tickets/:id' do
    ticket = Ticket.complete.find_by_id_or_token(params[:id]) || not_found
    @event = ticket.event || not_found
    headers['Referrer-Policy'] = 'no-referrer'
    email_html_csp!
    account = Account.new(name: ticket.name || ticket.account&.name)
    order = @event.orders.new
    order.tickets << ticket # in memory only: assigning tickets= would send a delete
    order.account = account
    header_image_url, = ticket.sender_info
    tickets_table = EmailHelper.render(:_tickets_table, event: @event, account: ticket.account)
    EmailHelper.html(:tickets, event: @event, order: order, account: account, tickets_table: tickets_table, header_image_url: header_image_url) do |content|
      content.gsub('%recipient.token%', '')
    end
  end

  get '/tickets/:id/edit' do
    @ticket = Ticket.find(params[:id]) || not_found
    @event = @ticket.event
    event_admins_only!
    request.xhr? ? partial(:modal_content, locals: { title: t('controllers.orders_admin.change_ticket_title'), form: :'events/ticket_form', form_locals: { ticket: @ticket } }) : erb(:'events/ticket')
  end

  post '/tickets/:id/edit' do
    @ticket = Ticket.find(params[:id]) || not_found
    @event = @ticket.event
    event_admins_only!
    if @ticket.update_attributes(name: params[:ticket][:name], email: params[:ticket][:email])
      flash[:notice] = t('controllers.orders_admin.ticket_updated')
      redirect "#{@event.path}/tickets"
    else
      flash.now[:error] = t('controllers.orders_admin.ticket_update_error')
      erb :'events/ticket'
    end
  end

  get '/tickets/:id/price' do
    @ticket = Ticket.find(params[:id]) || not_found
    @event = @ticket.event
    event_admins_only!
    partial :'events/ticket_price', locals: { ticket: @ticket }
  end

  post '/tickets/:id/price' do
    @ticket = Ticket.find(params[:id]) || not_found
    @event = @ticket.event
    event_admins_only!
    @ticket.set(discounted_price: params[:price])
    200
  end

  get '/tickets/:id/ticket_type' do
    @ticket = Ticket.find(params[:id]) || not_found
    @event = @ticket.event
    event_admins_only!
    partial :'events/ticket_type', locals: { ticket: @ticket }
  end

  post '/tickets/:id/ticket_type' do
    @ticket = Ticket.find(params[:id]) || not_found
    @event = @ticket.event
    event_admins_only!
    # set skips validation, so check here that the ticket type is this event's
    ticket_type = @event.ticket_types.find(params[:ticket_type_id]) || not_found
    @ticket.set(ticket_type_id: ticket_type.id)
    # set bypasses Ticket callbacks, so refresh the event's sold-out caches explicitly
    @event.refresh_sold_out_cache_and_notify_waitlist
    200
  end

  post '/e/:slug/tickets/:ticket_id/refund_and_destroy' do
    @event = event_from_params
    event_admins_only!
    ticket = @event.tickets.find(params[:ticket_id]) || not_found
    ticket.refund
    ticket.destroy
    redirect back
  end

  post '/e/:slug/tickets/:ticket_id/destroy' do
    @event = event_from_params
    event_admins_only!
    ticket = @event.tickets.find(params[:ticket_id]) || not_found
    ticket.destroy
    redirect back
  end
end
