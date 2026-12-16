require 'active_support/core_ext/integer/inflections'

Time::DATE_FORMATS.merge!(
  default: ->(time) { "#{time.to_fs(:date)}, #{time.to_fs(:time)}" },
  db_local: ->(time) { time.strftime('%Y-%m-%d %H:%M:%S') },
  date: ->(time) { time.to_date.to_s },
  no_year: ->(time) { "#{time.to_date.to_fs(:no_year)}, #{time.to_fs(:time)}" },
  short_no_year: ->(time) { "#{time.to_date.to_fs(:short_no_year)}, #{time.to_fs(:time)}" },
  month_year: ->(time) { "#{time.to_date.to_fs(:month_year)}, #{time.to_fs(:time)}" },
  time: ->(time) { time.strftime("#{(t = time.hour % 12) == 0 ? 12 : t}:%M#{time.strftime('%p').downcase}") },
  no_double_zeros: lambda { |time|
                     time.strftime("#{(t = time.hour % 12) == 0 ? 12 : t}#{time.strftime(':%M') unless time.strftime(':%M') == ':00'}#{time.strftime('%p').downcase}")
                   },
  date_no_double_zeros: lambda { |time|
    time.strftime("#{time.to_date.to_fs(:date)}, #{time.to_fs(:no_double_zeros)}")
  }
)

# Month and day names come from the locale (I18n.l), as strftime's are always English
Date::DATE_FORMATS.merge!(
  default: ->(date) { I18n.l(date, format: "%a #{date.day.ordinalize} %b %Y") },
  db_local: ->(date) { date.strftime('%Y-%m-%d') },
  no_year: ->(date) { I18n.l(date, format: "%a #{date.day.ordinalize} %B") },
  short_no_year: ->(date) { I18n.l(date, format: "%a #{date.day.ordinalize} %b") },
  birthday: ->(date) { I18n.l(date, format: "#{date.day.ordinalize} %b") },
  month_year: ->(date) { I18n.l(date, format: :month_year) },
  post: ->(date) { I18n.l(date, format: "#{date.day} %b#{" #{date.year}" unless date.year == Time.zone.today.year}") }
)

# Ruby's and ActiveSupport's own to_s (Rails 7.1 removed its to_default_s alias), for formats DATE_FORMATS lacks.
# The guard keeps a reload from aliasing the override below
module ActiveSupport
  class TimeWithZone
    alias_method :to_default_s, :to_s unless method_defined?(:to_default_s)

    def to_s(format = :default)
      if (formatter = Time::DATE_FORMATS[format])
        if formatter.respond_to?(:call)
          formatter.call(self).to_s
        else
          strftime(formatter)
        end
      else
        to_default_s
      end
    end
  end
end

class Time
  alias_method :to_default_s, :to_s unless method_defined?(:to_default_s)

  def to_s(format = :default)
    if (formatter = Time::DATE_FORMATS[format])
      if formatter.respond_to?(:call)
        formatter.call(self).to_s
      else
        strftime(formatter)
      end
    else
      to_default_s
    end
  end
end

class Date
  alias_method :to_default_s, :to_s unless method_defined?(:to_default_s)

  def to_s(format = :default)
    if (formatter = Date::DATE_FORMATS[format])
      if formatter.respond_to?(:call)
        formatter.call(self).to_s
      else
        strftime(formatter)
      end
    else
      to_default_s
    end
  end
end
