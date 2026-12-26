# An activity people apply to join, and their applications
module ActivityApplicationsHelpers
  QUESTION = 'Why do you want to join?'.freeze

  # @activity needs people to apply, and @account (the organisation's owner) is its admin
  def create_closed_activity(**attrs)
    create_organisation
    @activity = FactoryBot.create(:activity, organisation: @organisation, privacy: 'closed', application_questions: QUESTION, email: 'activity@example.com', **attrs)
  end

  def application_by(applicant, answer: 'To learn', **attrs)
    @activity.activity_applications.create!(account: applicant, status: 'Pending', answers: [[QUESTION, answer]], **attrs)
  end
end
