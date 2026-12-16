module EmailFields
  extend ActiveSupport::Concern

  MAGIC_TAGS = %w[firstname lastname fullname event_name event_when event_location event_url at_event_location_if_not_online organisation_name ticket_or_tickets tickets_are description_elements key_information_again].freeze
  RECIPIENT_TAGS = %w[firstname lastname fullname event_when ticket_or_tickets tickets_are description_elements].freeze

  # token: false for previews, which aren't sent: shown on a page, a working link token would let whoever is signed in
  # confirm an email address they don't receive
  def self.recipient_variables(event:, account:, orders: [], token: true)
    recipient_tag_values(event: event, account: account, orders: orders)
      .merge('token' => (account&.link_token_for_email if token), 'id' => account&.id&.to_s)
  end

  def self.replace_recipient_variables(text, variables)
    variables.reduce(text) do |html, (key, value)|
      html.gsub("%recipient.#{key}%", value.to_s)
    end
  end

  def self.replace_magic_tags(text, event:, account: nil, orders: [], recipient_variables: false, plain_text: false)
    html = text.to_s
    h = ->(value) { ERB::Util.html_escape(value.to_s) } # text is HTML (plain_text is derived from it below)

    if recipient_variables
      RECIPIENT_TAGS.each { |key| html = html.gsub("[#{key}]", "%recipient.#{key}%") }
    else
      recipient_tag_values(event: event, account: account, orders: orders).each do |key, value|
        html = html.gsub("[#{key}]", h.call(value))
      end
    end

    event_name = plain_text ? h.call(event.name) : "<a href='#{ENV['BASE_URI']}/e/#{event.slug}'>#{h.call(event.name)}</a>"
    html = html
           .gsub('[event_name]', event_name)
           .gsub('[event_link]', event_name) # deprecated: use [event_name]
           .gsub('[organisation_name]', h.call(event.organisation.name))
           .gsub('[event_location]', h.call(event.location))
           .gsub('[event_url]', "#{ENV['BASE_URI']}/e/#{event.slug}")
           .gsub(' [at_event_location_if_not_online]', event.online? ? '' : " #{h.call(I18n.t('models.email_fields.at_location', location: event.location))}")
           .gsub('[at_event_location_if_not_online]', event.online? ? '' : h.call(I18n.t('models.email_fields.at_location', location: event.location)))
           .gsub('[key_information_again]', event.extra_info_for_ticket_email ? "<p>#{h.call(I18n.t('models.email_fields.key_information_again'))}</p><hr><p>#{event.extra_info_for_ticket_email}</p>" : '')

    if plain_text
      # plain_text output is used as a subject, which EmailHelper::RecipientVariables makes untrusted
      # include_link_tags: false, otherwise Premailer reads <link href> paths off disk (e.g. /dev/zero)
      Premailer.new(html, with_html_string: true, adapter: 'nokogiri', input_encoding: 'UTF-8', include_link_tags: false)
               .to_plain_text
               .squish
    else
      html
    end
  end

  def self.recipient_tag_values(event:, account:, orders: [])
    # In the recipient's language: Mailer.deliver sends each language its own batch, but these are worked out first
    locale = Translation.locale?(account&.locale) ? account.locale : I18n.locale
    values = {
      'firstname' => account ? account.greeting_name : I18n.t('models.pmail.firstname_fallback', locale: locale),
      'lastname' => account&.lastname || '',
      'fullname' => account&.name.to_s,
      'event_when' => event.when_details(account.try(:time_zone)) || ''
    }

    if orders.present?
      ticket_count = orders.sum { |o| o.tickets.length }
      values['ticket_or_tickets'] = I18n.t('models.email_fields.ticket_or_tickets', count: ticket_count, locale: locale)
      values['tickets_are'] = I18n.t('models.email_fields.tickets_are', count: ticket_count, locale: locale)
      values['description_elements'] = orders.flat_map(&:description_elements).join(', ')
    else
      values['ticket_or_tickets'] = ''
      values['tickets_are'] = ''
      values['description_elements'] = ''
    end

    # EmailHelper::RecipientVariables does this for Mailgun; this covers replace_recipient_variables (previews) too
    values.transform_values { |value| EmailHelper.recipient_value(value) }
  end

  included do
    field :ticket_email_title, type: String
    field :ticket_email_greeting, type: String
    field :recording_email_title, type: String
    field :recording_email_greeting, type: String
    field :reminder_email_title, type: String
    field :reminder_email_body, type: String
    field :feedback_email_title, type: String
    field :feedback_email_body, type: String
  end

  class_methods do
    def email_human_attribute_names
      {
        ticket_email_title: I18n.t('models.email_fields.attribute_names.ticket_email_title'),
        ticket_email_greeting: I18n.t('models.email_fields.attribute_names.ticket_email_greeting'),
        recording_email_title: I18n.t('models.email_fields.attribute_names.recording_email_title'),
        recording_email_greeting: I18n.t('models.email_fields.attribute_names.recording_email_greeting'),
        reminder_email_title: I18n.t('models.email_fields.attribute_names.reminder_email_title'),
        reminder_email_body: I18n.t('models.email_fields.attribute_names.reminder_email_body'),
        feedback_email_title: I18n.t('models.email_fields.attribute_names.feedback_email_title'),
        feedback_email_body: I18n.t('models.email_fields.attribute_names.feedback_email_body')
      }
    end

    def email_hints
      {
        ticket_email_title: I18n.t('models.email_fields.hints.ticket_email_title'),
        ticket_email_greeting: I18n.t('models.email_fields.hints.ticket_email_greeting'),
        recording_email_title: I18n.t('models.email_fields.hints.recording_email_title'),
        recording_email_greeting: I18n.t('models.email_fields.hints.recording_email_greeting'),
        reminder_email_title: I18n.t('models.email_fields.hints.reminder_email_title'),
        reminder_email_body: I18n.t('models.email_fields.hints.reminder_email_body'),
        feedback_email_title: I18n.t('models.email_fields.hints.feedback_email_title'),
        feedback_email_body: I18n.t('models.email_fields.hints.feedback_email_body')
      }
    end
  end
end
