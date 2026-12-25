class Crediting
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include Currencies

  extend Dragonfly::Model

  belongs_to_without_parent_validation :account
  belongs_to_without_parent_validation :organisationship

  field :amount, type: Integer
  field :currency, type: String


  validates_presence_of :amount, :currency
end
