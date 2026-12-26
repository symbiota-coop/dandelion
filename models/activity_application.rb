class ActivityApplication
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :activity
  belongs_to_without_parent_validation :account, class_name: 'Account', inverse_of: :activity_applications
  belongs_to_without_parent_validation :statused_by, class_name: 'Account', inverse_of: :statused_activity_applications, optional: true

  field :answers, type: Array
  field :status, type: String
  field :statused_at, type: Time
  field :word_count, type: Integer
  field :via, type: String
  # What the applicant gave on the application form, which the activity's admins see whatever their account's privacy
  # settings, as they gave it to them. Nil if the form didn't ask or they left it blank
  field :location, type: String
  field :gender, type: String
  # Where location is, [lng, lat], for the map: looked up in the background once the application's made
  field :given_coordinates, type: Array
  # Whether someone not signed in made it with the email of an account that exists, so perhaps not the account's owner
  field :submitted_signed_out, type: Boolean

  def self.protected_attributes
    %w[location gender given_coordinates submitted_signed_out]
  end

  has_many :posts, as: :commentable, dependent: :destroy
  has_many :subscriptions, as: :commentable, dependent: :destroy
  has_many :comments, as: :commentable, dependent: :destroy
  has_many :comment_reactions, as: :commentable, dependent: :destroy

  # The location and gender viewer may see for each of these applications, by application id: what the applicant gave on
  # the form, or else the account's own if its privacy settings show it to viewer
  def self.details_shown_to(viewer, applications)
    accounts = Account.and(:id.in => applications.map(&:account_id))
    location_ids = accounts.with_location_shown_to(viewer).pluck(:id).to_set
    gender_ids = accounts.field_shown_to(viewer, :gender).pluck(:id).to_set
    applications.to_h do |application|
      [application.id, {
        location: application.location || (application.account.location if location_ids.include?(application.account_id)),
        gender: application.gender || (application.account.gender if gender_ids.include?(application.account_id))
      }]
    end
  end

  # The applications details_shown_to gives viewer a location for
  def self.with_location_shown_to(viewer)
    accounts = Account.and(:id.in => pluck(:account_id)).with_location_shown_to(viewer)
    self.and('$or' => [{ :location.ne => nil }, { location: nil, :account_id.in => accounts.pluck(:id) }])
  end

  # The applications details_shown_to gives viewer one of these genders for, and the rest
  def self.with_gender_shown_to(viewer, genders)
    self.and('$or' => gender_shown_conditions(viewer, genders))
  end

  def self.without_gender_shown_to(viewer, genders)
    self.and('$nor' => gender_shown_conditions(viewer, genders))
  end

  def self.gender_shown_conditions(viewer, genders)
    accounts = Account.and(:id.in => pluck(:account_id), :gender.in => genders).field_shown_to(viewer, :gender)
    [{ gender: { '$in' => genders } }, { gender: nil, account_id: { '$in' => accounts.pluck(:id) } }]
  end

  # The applications the map shows viewer: where the applicant gave a location, or else the account's own is one a map
  # shows viewer
  def self.with_coordinates_shown_to(viewer)
    accounts = Account.and(:id.in => pluck(:account_id), :coordinates.ne => nil).location_shown_to(viewer)
    self.and('$or' => [{ :given_coordinates.ne => nil }, { :account_id.in => accounts.pluck(:id) }])
  end

  # Where the map shows it, for the applications with_coordinates_shown_to gives
  def coordinates
    given_coordinates || account.coordinates
  end

  def lat
    coordinates[1] if coordinates
  end

  def lng
    coordinates[0] if coordinates
  end

  before_validation do
    self.word_count = answers.map { |_q, a| a }.join(' ').split.count if answers
  end

  after_create :look_up_given_coordinates, if: :location
  def look_up_given_coordinates
    # The account's have just been looked up if the applicant gave them as its location. Not if it may have been someone
    # else, so that nothing of the account's is ever taken for what they gave
    found = account.coordinates if !submitted_signed_out && account.location == location
    found ||= Geocoder.coordinates(location)&.reverse
    set(given_coordinates: found) if found.present?
  end
  handle_asynchronously :look_up_given_coordinates

  after_create :send_notification
  def send_notification
    Mailer.deliver(
      :activity_application,
      to: activity.admins,
      subject: -> { I18n.t('models.activity_application.application_subject', activity_name: activity.name) },
      locals: { account: account, activity: activity, activity_application: self }
    )
  end
  handle_asynchronously :send_notification

  def accept
    activity.activityships.create account: account

    Mailer.deliver(
      :accepted,
      to: account,
      subject: -> { I18n.t('models.activity_application.accepted_subject', activity_name: activity.name) },
      locals: { activity: activity },
      **({ reply_to: activity.email } if activity.email)
    )
  end

  def self.statuses
    ['Pending', 'To interview', 'On hold', 'Accepted', 'Rejected, to contact', 'Rejected, contacted']
  end

  # A status (stored in English) in the page's language
  def self.status_name(status)
    I18n.t("models.activity_application.statuses.#{status.to_s.downcase.gsub(/\W+/, '_')}", default: status.to_s)
  end

  def self.with_status(status)
    self.and(status: status)
  end

  # Those someone accepted, rejected or otherwise set the status of, and those a given account did
  def self.statused
    self.and(:statused_by.ne => nil)
  end

  def self.statused_by(account_id)
    self.and(statused_by: account_id)
  end

  # The ids of the accounts that set their statuses
  def self.statused_by_ids
    pluck(:statused_by).compact.uniq
  end

  def self.outstanding
    self.and(:status.nin => ['Rejected, to contact', 'Rejected, contacted'])
  end

  def self.pending
    self.and(status: 'Pending')
  end

  def self.accepted
    self.and(status: 'Accepted')
  end

  def accepted?
    status == 'Accepted'
  end

  def self.rejected
    self.and(:status.in => ['Rejected, to contact', 'Rejected, contacted'])
  end

  def rejected?
    ['Rejected, to contact', 'Rejected, contacted'].include?(status)
  end

  def discussers
    activity.admins
  end
end
