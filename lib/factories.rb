FactoryBot.define do
  factory :account do
    sequence(:name) { |n| "Account #{n}" }
    sequence(:email) { |n| "account#{n}@#{ENV['DOMAIN']}" }
    sequence(:password) { |_n| Account.generate_password }
    location { '111 28, Sweden' }
  end

  factory :organisation do
    sequence(:name) { |n| "Organisation #{n}" }
    sequence(:slug) { |n| "organisation-#{n}" }
    stripe_pk { ENV['STRIPE_PK'] }
    stripe_sk { ENV['STRIPE_SK'] }
    emails_approved_at { Time.now }
    account
  end

  factory :organisationship do
    organisation
    account
  end

  factory :activity do
    sequence(:name) { |n| "Activity #{n}" }
    sequence(:slug) { |n| "activity-#{n}" }
    organisation
    account { organisation.account }

    after(:create) do |activity|
      activity.activityships.find_or_create_by(account: activity.account).set(admin: true) if activity.account
    end
  end

  factory :activityship do
    activity
    account
  end

  factory :local_group do
    sequence(:name) { |n| "Local Group #{n}" }
    sequence(:slug) { |n| "local-group-#{n}" }
    geometry do
      %({
        "type": "Polygon",
        "coordinates": [
          [
            [
              18.069074443876616,
              59.32893414167211
            ],
            [
              18.059304144039203,
              59.32573404852559
            ],
            [
              18.065591933468454,
              59.32154566896662
            ],
            [
              18.078523660000855,
              59.320920425484616
            ],
            [
              18.076072668527303,
              59.328050293108475
            ],
            [
              18.069074443876616,
              59.32893414167211
            ]
          ]
        ]
      })
    end
    organisation
    account { organisation.account }

    after(:create) do |local_group|
      local_group.local_groupships.find_or_create_by(account: local_group.account).set(admin: true) if local_group.account
    end
  end

  factory :local_groupship do
    local_group
    account
  end

  factory :gathering do
    sequence(:name) { |n| "Gathering #{n}" }
    sequence(:slug) { |n| "gathering-#{n}" }
    stripe_pk { ENV['STRIPE_PK'] }
    stripe_sk { ENV['STRIPE_SK'] }
    currency { 'GBP' }
    listed { true }
    enable_teams { true }
    enable_timetables { true }
    enable_rotas { true }
    enable_contributions { true }
    enable_inventory { true }
    enable_budget { true }
    account

    trait :public do
      privacy { 'public' }
    end
  end

  factory :ticket_type do
    sequence(:name) { |n| "Ticket Type #{n}" }
    price_or_range_submitted { true }
    price_or_range { 0 }
    # Fixed, so a test can buy several tickets whichever tests ran before it
    quantity { 100 }
    event
  end

  factory :event do
    sequence(:name) { |n| "Event #{n}" }
    sequence(:start_time) { |n| Time.now + 1.month + n.days }
    sequence(:end_time) { |n| Time.now + 1.month + (n + 1).days }
    location { '111 28, Sweden' }
    currency { 'GBP' }
    organisation
    account { organisation.account }
    last_saved_by { account }

    transient do
      prices { [] }
    end

    trait :evergreen do
      evergreen { true }
      start_time { nil }
      end_time { nil }
      location { nil }
    end

    after(:create) do |event, evaluator|
      evaluator.prices.each do |price|
        create(:ticket_type, event: event, price_or_range: price)
      end
      event.reload
    end
  end

  factory :event_boost do
    event
    account { event.account }
    start_time { Time.zone.now.beginning_of_hour + 2.hours }
    hours { 1 }
    currency { 'GBP' }
    hourly_amount { EventBoost.minimum_hourly_amount(currency) }
    payment_completed { true }

    trait :pending_payment do
      payment_completed { false }
    end
  end

  factory :discount_code do
    trait :for_event do
      association :codeable, factory: :event
    end
  end

  factory :event_tag do
    sequence(:name) { |n| "tag-#{n}" }
  end

  factory :carousel do
    sequence(:name) { |n| "Carousel #{n}" }
    organisation
  end

  factory :pmail do
    sequence(:subject) { |n| "Subject #{n}" }
    sequence(:from) { |n| "Account #{n} <account#{n}@#{ENV['DOMAIN']}>" }
    sequence(:body) { |n| "Body text #{n}" }
    organisation
    account { organisation.account }
  end
end
