class Attachment
  include Mongoid::Document
  include Mongoid::Timestamps
  include CoreExtensions
  include RejectsActiveContent

  extend Dragonfly::Model

  belongs_to_without_parent_validation :organisation

  # Those whose file name contains q, any case
  def self.file_name_matching(q)
    self.and(file_name: /#{Regexp.escape(q)}/i)
  end

  field :file_uid, type: String
  field :file_name, type: String
  field :cid, type: String

  validates_presence_of :file
  dragonfly_accessor :file
end

