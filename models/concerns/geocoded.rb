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
end
