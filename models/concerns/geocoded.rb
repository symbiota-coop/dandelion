module Geocoded
  extend ActiveSupport::Concern

  class_methods do
    # Those that have been placed on the map
    def with_coordinates
      self.and(:coordinates.ne => nil)
    end
  end

  included do
    include Geocoder::Model::Mongoid
    geocoded_by :location
    def lat
      coordinates[1] if coordinates
    end

    def lng
      coordinates[0] if coordinates
    end
  end

  # Google's time zone for the coordinates, or nil if it has none or can't be asked
  def time_zone_at_coordinates
    Timezone.lookup(*coordinates.reverse)
  rescue Timezone::Error::InvalidZone, Timezone::Error::InvalidConfig, Timezone::Error::Google
    nil
  end
end
