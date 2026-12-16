class OrganisationTier
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions

  belongs_to_without_parent_validation :organisation

  field :name, type: String
  field :description, type: String
  field :threshold, type: Integer
  field :discount, type: Integer
  field :gc_plan_id, type: String

  validates_presence_of :name, :threshold, :discount

  def self.human_attribute_name(attr, options = {})
    {
      gc_plan_id: I18n.t('models.organisation_tier.label_gc_plan_id')
    }[attr.to_sym] || super
  end
end
