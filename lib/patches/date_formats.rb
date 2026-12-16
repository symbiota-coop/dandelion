require 'active_support/core_ext/integer/inflections'

# The formats come from the locale (dandelion_dates in app/locale/<locale>/dates.yml): their order, whether days are
# ordinals (5th) and whether the clock is 12-hour, and I18n.l puts in month and day names, as strftime's are English
module LocaleDates
  def self.day(date)
    I18n.t('dandelion_dates.ordinal_days') ? date.day.ordinalize : date.day.to_s
  end

  def self.date(date, format, **values)
    I18n.l(date, format: I18n.t("dandelion_dates.#{format}", day: day(date), **values))
  end

  # 2:30pm, or 14:30; without minutes on the hour, 2pm or 14h
  def self.clock(time, drop_zero_minutes: false)
    minutes = time.strftime(':%M') unless drop_zero_minutes && time.min.zero?
    if I18n.t('dandelion_dates.twelve_hour')
      "#{(t = time.hour % 12) == 0 ? 12 : t}#{minutes}#{time.strftime('%p').downcase}"
    else
      minutes ? "#{time.hour}#{minutes}" : I18n.t('dandelion_dates.on_the_hour', hour: time.hour)
    end
  end
end

Time::DATE_FORMATS.merge!(
  default: ->(time) { "#{time.to_fs(:date)}, #{time.to_fs(:time)}" },
  db_local: ->(time) { time.strftime('%Y-%m-%d %H:%M:%S') },
  date: ->(time) { time.to_date.to_s },
  no_year: ->(time) { "#{time.to_date.to_fs(:no_year)}, #{time.to_fs(:time)}" },
  short_no_year: ->(time) { "#{time.to_date.to_fs(:short_no_year)}, #{time.to_fs(:time)}" },
  month_year: ->(time) { "#{time.to_date.to_fs(:month_year)}, #{time.to_fs(:time)}" },
  time: ->(time) { LocaleDates.clock(time) },
  no_double_zeros: ->(time) { LocaleDates.clock(time, drop_zero_minutes: true) },
  date_no_double_zeros: ->(time) { "#{time.to_date.to_fs(:date)}, #{time.to_fs(:no_double_zeros)}" }
)

Date::DATE_FORMATS.merge!(
  default: ->(date) { LocaleDates.date(date, :default) },
  db_local: ->(date) { date.strftime('%Y-%m-%d') },
  no_year: ->(date) { LocaleDates.date(date, :no_year) },
  short_no_year: ->(date) { LocaleDates.date(date, :short_no_year) },
  birthday: ->(date) { LocaleDates.date(date, :birthday) },
  month_year: ->(date) { I18n.l(date, format: :month_year) },
  post: ->(date) { LocaleDates.date(date, date.year == Time.zone.today.year ? :post : :post_with_year, plain_day: date.day) }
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
