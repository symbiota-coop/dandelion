class Notification
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include NotificationTypes

  belongs_to_without_parent_validation :circle, polymorphic: true
  belongs_to_without_parent_validation :notifiable, polymorphic: true

  field :type, type: String

  def self.circle_types
    %w[Account Gathering Activity LocalGroup Organisation]
  end

  def self.notifiable_types
    %w[Gathering Mapplication Membership Teamship Spend Account Tactivity Shift Attendance Team Option Rota Timetable Comment CommentReaction Payment InventoryItem Event Organisation Order EventFeedback]
  end

  def circle_url
    case circle
    when Gathering
      "#{ENV['BASE_URI']}/g/#{circle.slug}"
    when Account
      "#{ENV['BASE_URI']}/u/#{circle.username}"
    when Activity, LocalGroup
      "#{ENV['BASE_URI']}#{circle.path}"
    when Organisation
      circle.url
    end
  end

  validates_presence_of :type

  before_validation do
    errors.add(:type, I18n.t('models.notification.type_not_found')) unless Notification.types.include?(type)
  end

  def self.mailable_types
    %w[created_gathering created_team created_timetable created_rota created_spend]
  end

  after_create :send_email
  def send_email
    return unless Notification.mailable_types.include?(type)

    Mailer.deliver(
      :notification,
      to: circle.discussers.map { |account| account.mail_recipient(unsubscribe_tokens_for(account)) },
      subject: "[#{circle.name}] #{Nokogiri::HTML(sentence).text}",
      locals: { notification: self, circle: circle }
    )
  end
  handle_asynchronously :send_email

  # A gathering's emails link to unsubscribe account from it (emails/notification)
  def unsubscribe_tokens_for(account)
    circle.is_a?(Gathering) ? { 'gathering_unsubscribe_token' => account.unsubscribe_token_for(circle) } : {}
  end
end
