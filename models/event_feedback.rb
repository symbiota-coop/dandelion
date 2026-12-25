class EventFeedback
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include Searchable

  include Mongoid::Paranoia

  belongs_to_without_parent_validation :event, optional: true
  belongs_to_without_parent_validation :account

  has_many :account_contributions, dependent: :nullify

  has_many :notifications, as: :notifiable, dependent: :destroy

  field :answers, type: Array
  field :publicly_visible, type: Boolean
  field :anonymous, type: Boolean
  field :public_answers, type: Array
  field :rating, type: Integer
  field :response, type: String
  field :has_public_answers, type: Boolean

  def self.protected_attributes
    %w[response public_answers has_public_answers answers]
  end

  validates_inclusion_of :rating, in: 1..5, allow_nil: true
  validates_uniqueness_of :event, scope: :account, allow_nil: true, conditions: -> { self.and(deleted_at: nil) }, message: ->(*) { I18n.t('models.event_feedback.already_has_your_feedback') }

  before_validation do
    self.has_public_answers = public_answers.present?
    self.answers = nil unless answers&.any? { |_q, a| a.present? }
    errors.add(:response, I18n.t('models.event_feedback.response_cannot_be_set_when_feedback_is_anonymous')) if response_changed? && response.present? && !respondable?
  end

  after_save do
    event.clear_cache if event
  end
  after_destroy do
    event.clear_cache if event
    clear_event_feedback_report_stash
  end

  def circle
    account
  end

  def respondable?
    publicly_visible? || !anonymous?
  end

  after_create do
    clear_event_feedback_report_stash
    notifications.create! circle: circle, type: 'left_feedback' unless anonymous || event&.secret?
  end

  # Its Atlas Search index (event_feedbacks) maps dynamically, so answers' [question, answer] pairs are searched too. The
  # regex search outside production doesn't look inside them, so finds only responses
  def self.search_fields
    %w[answers response]
  end

  def self.rated
    self.and(:deleted_at => nil, :rating.ne => nil)
  end

  def self.with_rating
    self.and(:rating.ne => nil)
  end

  def self.with_answers
    self.and(:answers.ne => nil)
  end

  # How many gave each rating, 1 to 5
  def self.rating_counts
    rated.pluck(:rating).map(&:to_i).tally
  end

  # The newest 5-star feedback with public answers from each of up to 15 accounts with an image that have signed in and
  # aren't hidden, newest first, for the home page
  def self.recent_five_star_from_people
    eligible_account_ids = Account.and(has_image: true, has_signed_in: true, hidden: false).pluck(:id)
    pipeline = [
      { '$match' => {
        'deleted_at' => nil,
        'anonymous' => false,
        'has_public_answers' => true,
        'rating' => 5,
        'account_id' => { '$in' => eligible_account_ids }
      } },
      { '$sort' => { 'account_id' => 1, 'created_at' => -1 } },
      { '$group' => { '_id' => '$account_id', 'feedback' => { '$first' => '$$ROOT' } } },
      { '$replaceRoot' => { 'newRoot' => '$feedback' } },
      { '$sort' => { 'created_at' => -1 } },
      { '$limit' => 15 } # the home page shows the first 10 whose image isn't a logo
    ]
    collection.aggregate(pipeline).map { |doc| new(doc.select { |k, _v| fields.keys.include?(k.to_s) }) }
  end

  def self.average_rating
    ratings = rated.pluck(:rating)
    return if ratings.empty?

    ratings = ratings.map(&:to_i)
    (ratings.inject(:+).to_f / ratings.length).round(1)
  end

  def self.ratings
    1.upto(5).to_h do |i|
      [i.times.map { '<i class="bi bi-star-fill"></i>' }.join, i]
    end
  end

  def self.update_event_feedbacks_as_facilitator_details
    Account.and(:event_feedbacks_as_facilitator_count.ne => nil).update_all(event_feedbacks_as_facilitator_count: nil, event_feedbacks_as_facilitator_average_rating: nil, past_events_as_facilitator_count: nil)
    event_tags_by_id = EventTag.pluck(:id, :name).to_h
    Account.and(:id.in => EventFacilitation.pluck(:account_id)).each do |account|
      # puts account.username
      event_ids = account.event_facilitations.pluck(:event_id)
      rated = EventFeedback.unscoped.and(:event_id.in => event_ids).rated
      events = Event.past.and(:id.in => event_ids)
      # Cached for facilitator info (accounts/_facilitator_info.erb), which would otherwise run these queries for each
      # account it shows
      account.set(
        event_feedbacks_as_facilitator_count: rated.count,
        event_feedbacks_as_facilitator_average_rating: rated.avg(:rating)&.round(1),
        past_events_as_facilitator_count: events.count
      )
      event_tag_ids = EventTagship.and(:event_id.in => events.pluck(:id)).pluck(:event_tag_id)
      tag_frequency = event_tag_ids.group_by(&:itself).transform_values(&:count)
      event_tag_names = tag_frequency.sort_by { |_id, count| -count }.map { |id, _count| event_tags_by_id[id] }
      account.set(event_tag_names: event_tag_names)
    end
  end

  after_create :send_feedback
  after_create :generate_public_answers, if: -> { rating == 5 && publicly_visible? && answers&.length == 1 }
  def send_feedback
    return unless event

    Mailer.deliver(
      :event_feedback,
      to: event.accounts_receiving_feedback,
      subject: -> { "#{rating.times.each.map { '★' }.join if rating} #{event.name}/#{anonymous? ? I18n.t('models.event_feedback.anonymous') : account.name}" },
      locals: { event_feedback: self, event: event }
    )
  end
  handle_asynchronously :send_feedback

  def send_response
    return if anonymous
    return unless response

    Mailer.deliver(
      :event_feedback_response,
      to: account,
      subject: -> { I18n.t('models.event_feedback.response_subject', organisation_name: event.organisation.name, event_name: event.name) },
      locals: { event_feedback: self, event: event },
      reply_to: event.email || event.organisation&.reply_to
    )
  end
  handle_asynchronously :send_response

  def send_destroy_notification(destroyed_by)
    Mailer.deliver(
      :event_feedback_destroyed,
      to: event.accounts_receiving_feedback,
      subject: -> { I18n.t('models.event_feedback.destroyed_subject', name: destroyed_by.name, event_name: event.name) },
      locals: { event_feedback: self, event: event, destroyed_by: destroyed_by }
    )
  end
  handle_asynchronously :send_destroy_notification

  def clear_event_feedback_report_stash
    return unless event

    Stash.and(:key.in => Translation::LOCALES.keys.map { |locale| Fragment.localized_key("/e/#{event.slug}/feedback_report", locale) }).destroy_all
  end

  def generate_public_answers
    return unless rating == 5
    return unless publicly_visible?
    return if public_answers.present?
    return unless answers&.length == 1

    q, a = answers.first
    return unless a.present?

    extract = public_answer_extract(a)
    return unless extract.present?

    reload
    return if public_answers.present?

    self.public_answers = [[q, extract]]
    save
  end
  handle_asynchronously :generate_public_answers

  def public_answer_extract(answer)
    candidate = OpenRouter.chat(%(Pick one or two sentences from the feedback below to quote publicly, as praise for the event.

Further instructions (don't mention in your response):
- Copy the sentences verbatim
- Do not add quotation marks or any other text
- Only pick sentences that praise the event or say what someone enjoyed or got from it, preferring the most vivid and specific
- Never pick a suggestion, request, question or criticism, even a polite one, or a sentence that contains one. One short sentence of praise is better than adding one of these
- If no sentence is praise, reply with just NONE

The feedback:

#{answer})).to_s.strip.gsub(/\A["“”']+|["“”']+\z/, '').strip
    # Checked here as well as against the answer, which may have 'none' in it ('second to none')
    return if candidate.blank? || candidate.match?(/\Anone\.?\z/i)

    normalised_answer = normalised_public_text(answer)
    from_answer = candidate.split(/(?<=[.!?])\s+/).map(&:strip).reject(&:blank?).all? { |sentence| normalised_answer.include?(normalised_public_text(sentence)) }
    candidate if from_answer
  end

  def normalised_public_text(text)
    text.to_s.downcase.gsub(/\s+/, ' ').strip
  end

  def self.joined(base_header: '')
    order('created_at desc').and(:answers.ne => nil).map do |ef|
      next unless ef.event

      "#{base_header}# Feedback on #{ef.event.name}, #{ef.event.when_details(ENV['DEFAULT_TIME_ZONE'])} at #{ef.event.location}\n\n#{ef.answers.map { |q, a| "#{base_header}## #{q}\n#{a}" }.join("\n\n")}"
    end.compact.join("\n\n")
  end

  def self.email_viewer?(event_feedback, account)
    account && event_feedback && event_feedback.event && Event.email_viewer?(event_feedback.event, account)
  end

  def self.generate_csv(account:, event: nil)
    event_feedbacks = order('created_at desc')
    questions = event&.questions_a_from_event_feedbacks || []
    CSV.generate do |csv|
      row = %w[id name email anonymous rating]
      questions.each { |q| row << q }
      row += %w[response created_at]
      csv << row
      event_feedbacks.each do |ef|
        show_email = EventFeedback.email_viewer?(ef, account)
        name = if ef.anonymous? || !ef.account
                 'Anonymous'
               else
                 ef.account.name.to_s
               end
        email = if show_email && ef.account && !ef.anonymous?
                  ef.account.email.to_s
                else
                  ''
                end
        row = [
          ef.id.to_s,
          name,
          email,
          ef.anonymous? ? 'yes' : 'no',
          ef.rating.to_s
        ]
        questions.each { |q| row << (ef.answers || []).to_h[q] }
        row += [
          ef.response,
          ef.created_at.to_fs(:db_local)
        ]
        csv << row
      end
    end
  end
end
