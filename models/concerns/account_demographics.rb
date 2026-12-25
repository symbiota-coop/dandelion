# The ages and genders /stats pages show of a set of accounts (app/views/_stats.erb): each is a class method, so it runs
# on whatever criteria it's called on (`@event.attendees.gender_counts`)
module AccountDemographics
  extend ActiveSupport::Concern

  WOMEN = ['Woman', 'Cis Woman'].freeze
  MEN = ['Man', 'Cis Man'].freeze

  class_methods do
    def with_date_of_birth
      self.and(:date_of_birth.ne => nil)
    end

    def without_date_of_birth
      self.and(date_of_birth: nil)
    end

    # The youngest with a date of birth that isn't in the future
    def youngest
      with_date_of_birth.and(:date_of_birth.lte => Time.zone.today).order('date_of_birth desc').first
    end

    # The oldest with a date of birth less than 99 years ago
    def oldest
      with_date_of_birth.and(:date_of_birth.gte => 99.years.ago).order('date_of_birth asc').first
    end

    # Those in their twenties for 20, and so on
    def in_their(decade)
      self.and(:date_of_birth.lte => (Date.current - decade.years)).and(:date_of_birth.gt => (Date.current - (decade + 10).years))
    end

    # How many are women, men, of another gender, or haven't said
    def gender_counts
      {
        women: self.and(:gender.in => WOMEN).count,
        men: self.and(:gender.in => MEN).count,
        other: self.and(:gender.nin => WOMEN + MEN + [nil]).count,
        unknown: self.and(gender: nil).count
      }
    end
  end
end
