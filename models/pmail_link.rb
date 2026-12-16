class PmailLink
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  DEVICE_CLICK_FIELDS = {
    'desktop' => :desktop_clicks,
    'mobile' => :mobile_clicks,
    'tablet' => :tablet_clicks
  }.freeze

  LINK_TOKEN = /(link|sign_in)_token=/

  belongs_to_without_parent_validation :pmail

  field :url, type: String
  field :clicks, type: Integer
  field :desktop_clicks, type: Integer
  field :mobile_clicks, type: Integer
  field :tablet_clicks, type: Integer
  field :other_clicks, type: Integer

  validates_presence_of :url

  before_validation do
    if url
      errors.add(:url, I18n.t('models.pmail_link.url_is_invalid')) unless HttpUrl.valid?(url)
      errors.add(:url, I18n.t('models.pmail_link.url_cannot_contain_a_link_token')) if url.match?(LINK_TOKEN)
    end
  end

  def record_click!(device_type: nil)
    field = DEVICE_CLICK_FIELDS[device_type.to_s] || :other_clicks
    inc(clicks: 1, field => 1)
  end

  def device_breakdown?
    desktop_clicks.to_i.positive? || mobile_clicks.to_i.positive? || tablet_clicks.to_i.positive?
  end

  def event
    return unless (uri = HttpUrl.parse(url))

    result = "#{uri.scheme}://#{uri.host}#{uri.path}"

    return unless (match = result.match(%r{\A#{ENV['BASE_URI']}/e/([a-z0-9-]+)\Z}))

    Event.find_by(slug: match[1])
  end
end
