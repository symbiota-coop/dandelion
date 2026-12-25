module CoreExtensions
  extend ActiveSupport::Concern

  # Fields to auto-strip HTML from
  SANITIZED_FIELDS = %i[name title subject].freeze

  # Fields that identify a record (get full-width text input in admin)
  IDENTIFYING_FIELDS = (%i[slug email username key] + SANITIZED_FIELDS).freeze

  # Fields to exclude from auto-generated admin_fields
  ADMIN_FIELDS_EXCLUDED = %w[_id _type created_at updated_at deleted_at crypted_password].freeze

  # Field name patterns that suggest specific admin field types
  ADMIN_FIELD_PATTERNS = {
    url: /(\A|_)url\z|website/
  }.freeze

  included do
    after_initialize :convert_nil_booleans_to_false
    before_validation :convert_nil_booleans_to_false
    before_validation :sanitize_fields
  end

  def convert_nil_booleans_to_false
    return if flagged_for_destroy?

    self.class.fields.each do |field_name, field|
      send("#{field_name}=", false) if field.type == Mongoid::Boolean && send(field_name).nil?
    rescue Mongoid::Errors::AttributeNotLoaded
      next
    end
  end

  class_methods do
    # Query filters every model shares, so templates needn't build them (Dandelion/ViewQuery): each runs on whatever
    # criteria it's called on, like `event.orders.complete.of_account(current_account)`
    def of_account(account)
      self.and(account: account)
    end

    def other_than(record)
      self.and(:id.ne => record.id)
    end

    # The accounts these records (memberships, applications...) belong to
    def their_accounts
      Account.and(:id.in => pluck(:account_id))
    end

    # Joins (memberships, organisationships...) whose account is an admin
    def as_admin
      self.and(admin: true)
    end

    # Joins whose account hasn't hidden that they're a member
    def shown
      self.and(hide_membership: false)
    end

    def with_ids(ids)
      self.and(:id.in => ids)
    end

    # These records by their id as a string, with only the fields given if only is
    def index_by_id(ids, only: nil)
      records = with_ids(ids)
      records = records.only(*only) if only
      records.index_by { |record| record.id.to_s }
    end

    # [name, id] of each, for a select, sorted by order
    def name_options(order = 'name asc')
      self.order(order).pluck(:name, :id)
    end

    # The hint shown under a form field (lib/form_builder.rb): hints.<model>.<field> in app/locale, or its new or edit
    # form where they differ. A hint built from values in code comes from the model's computed_hint
    def field_hint(field, new_record: true)
      computed = computed_hint(field) if respond_to?(:computed_hint)
      return computed if computed

      text = I18n.t(field, scope: [:hints, model_name.i18n_key], default: nil)
      text.is_a?(Hash) ? text[new_record ? :new : :edit] : text
    end

    def assignable_foreign_keys
      []
    end

    # Setters other than fields that forms use, e.g. TicketType's price_or_range
    def virtual_attributes
      []
    end

    # The keys mass_assigning lets through: permitted_attributes if the model lists them, otherwise its own fields,
    # less ids, timestamps, foreign keys and the fields that store an attachment (<attachment>_uid etc.), plus
    # assignable_foreign_keys, attachments and remove_<attachment>, nested attributes and virtual_attributes. Every
    # other setter Mongoid or Dragonfly generates, like has_many <name>_ids= (which re-parents the given records),
    # deleted_at= or retained_<attachment>=, is never assignable. Fields are let through by default: a field forms
    # mustn't set goes in protected_attributes, which mass_assigning raises on
    def form_attributes
      @form_attributes ||= if respond_to?(:permitted_attributes)
                             permitted_attributes.map(&:to_s)
                           else
                             foreign_keys = relations.values.grep(Mongoid::Association::Referenced::BelongsTo).flat_map do |rel|
                               [rel.foreign_key, (rel.inverse_type if rel.polymorphic?)].compact.map(&:to_s)
                             end
                             attachments = respond_to?(:dragonfly_attachment_classes) ? dragonfly_attachment_classes.map { |klass| klass.attribute.to_s } : []
                             own_fields = fields.keys - %w[_id _type created_at updated_at deleted_at] - foreign_keys
                             own_fields = own_fields.reject { |f| attachments.any? { |a| f.start_with?("#{a}_") } }
                             own_fields +
                               assignable_foreign_keys.map(&:to_s) +
                               attachments.flat_map { |a| [a, "remove_#{a}"] } +
                               nested_attributes.keys +
                               virtual_attributes.map(&:to_s)
                           end
    end

    def validates_same_parent(child, via:)
      before_validation do
        errors.add(child, I18n.t('models.core_extensions.same_parent', parent: via)) if send(child) && send(via) && send(child).send("#{via}_id") != send("#{via}_id")
      end
    end

    # Link fields: only http(s), so a javascript: URL can't run script when clicked. A bare domain gets https:// in front
    def validates_http_url(*fields)
      before_validation do
        fields.each do |f|
          url = HttpUrl.normalize(send(f))
          send("#{f}=", url)
          errors.add(f, I18n.t('models.core_extensions.http_url')) if url && !HttpUrl.valid?(url)
        end
      end
    end

    def admin_fields
      auto_admin_fields
    end

    def auto_admin_fields # rubocop:disable Metrics/PerceivedComplexity -- numbered steps in the order the fields are shown, each a simple loop skipping what an earlier one added
      result = {}

      # 1. Add all identifying fields at top (before checkboxes)
      found_identifying_field = false
      IDENTIFYING_FIELDS.map(&:to_s).each do |f|
        next unless fields.key?(f)

        result[f.to_sym] = { type: :text, full: true }
        found_identifying_field = true
      end
      if !found_identifying_field && method_defined?(:summary)
        result[:summary] = { type: :text, edit: false }
      elsif !found_identifying_field
        result[:id] = { type: :text, disabled: true }
      end
      result[:password] = :password if method_defined?(:password)

      # Prep: Detect dragonfly accessors (must have *_uid field AND dragonfly accessor method)
      dragonfly_fields = fields.keys.select { |f| f.end_with?('_uid') }.map { |f| f.sub(/_uid\z/, '') }.select do |name|
        # Dragonfly creates a *_stored? method for actual accessors
        method_defined?(:"#{name}_stored?")
      end
      belongs_to_fields = reflect_on_all_associations(:belongs_to).flat_map do |assoc|
        assoc.polymorphic? ? ["#{assoc.name}_id", "#{assoc.name}_type"] : ["#{assoc.name}_id"]
      end

      # Prep: Collect checkboxes separately
      checkboxes = {}
      fields.keys.sort.each do |field_name|
        field_def = fields[field_name]
        next unless field_def.type.to_s =~ /Boolean|TrueClass|FalseClass/
        next if ADMIN_FIELDS_EXCLUDED.include?(field_name)

        checkboxes[field_name.to_sym] = { type: :check_box, index: false }
      end

      # 2. Add checkboxes (sorted alphabetically, before belongs_to)
      checkboxes.each { |k, v| result[k] = v }

      # 3. Add belongs_to associations as :lookup (sorted alphabetically)
      reflect_on_all_associations(:belongs_to).sort_by(&:name).each do |assoc|
        if assoc.polymorphic?
          result[:"#{assoc.name}_type"] = :select
          result[:"#{assoc.name}_id"] = :id
        else
          result[:"#{assoc.name}_id"] = :lookup
        end
      end

      # 4. Add has_many associations as :collection (sorted alphabetically)
      reflect_on_all_associations(:has_many).sort_by(&:name).each do |assoc|
        next if assoc.options[:as] # Skip polymorphic (as: :notifiable etc)

        result[assoc.name] = :collection
      end

      # 5. Process Mongoid fields (sorted alphabetically, excluding checkboxes)
      fields.keys.sort.each do |field_name|
        field_def = fields[field_name]
        next if ADMIN_FIELDS_EXCLUDED.include?(field_name)
        next if IDENTIFYING_FIELDS.map(&:to_s).include?(field_name) # Already added at top
        next if dragonfly_fields.any? { |df| field_name == "#{df}_uid" } # Skip dragonfly uid fields only
        next if belongs_to_fields.include?(field_name)
        next if checkboxes.key?(field_name.to_sym) # Skip checkboxes (already added)

        # Skip dragonfly cache fields (e.g., image_cache if image is a dragonfly accessor)
        if field_name.end_with?('_cache')
          base_field = field_name.sub(/_cache\z/, '')
          next if dragonfly_fields.include?(base_field)
        end

        admin_type = mongoid_type_to_admin_type(field_name, field_def.type)
        result[field_name.to_sym] = admin_type if admin_type
      end

      # 6. Add dragonfly accessors as :image or :file (sorted alphabetically)
      dragonfly_fields.sort.each do |df_field|
        result[df_field.to_sym] = df_field.include?('image') ? :image : :file
      end

      result
    end

    private

    def mongoid_type_to_admin_type(field_name, mongoid_type)
      case mongoid_type.to_s
      when 'String'
        string_field_admin_type(field_name)
      when 'Integer', 'Float', 'BigDecimal'
        :number
      when 'Mongoid::Boolean', 'Boolean', 'TrueClass', 'FalseClass'
        :check_box
      when 'Date'
        :date
      when 'Time', 'DateTime', 'ActiveSupport::TimeWithZone'
        :datetime
      when 'Array', 'Hash'
        { type: :text_area, disabled: true, index: false }
      when 'BSON::ObjectId'
        nil # Skip ObjectId fields
      else
        :text
      end
    end

    def string_field_admin_type(field_name)
      return :select if select_method_for?(field_name)

      return { type: :text, full: true } if IDENTIFYING_FIELDS.map(&:to_s).include?(field_name.to_s)

      ADMIN_FIELD_PATTERNS.each do |admin_type, pattern|
        return admin_type if field_name.to_s.match?(pattern)
      end
      :text_area
    end

    # Check if a select options method exists for this field
    # e.g., status -> statuses, type -> types, currency -> currencies
    # For polymorphic: commentable -> commentable_types
    def select_method_for?(field_name, polymorphic: false)
      field_str = field_name.to_s
      if polymorphic
        respond_to?(:"#{field_str}_types", true)
      else
        # Try pluralized form (e.g., statuses, types, currencies)
        respond_to?(:"#{field_str.pluralize}", true)
      end
    end

    def belongs_to_without_parent_validation(name, **opts)
      original_opts = opts.dup

      opts[:optional]  = true
      opts[:validate]  = false

      belongs_to(name, **opts) # rubocop:disable Dandelion/BelongsTo -- this is belongs_to_without_parent_validation, which the cop points to

      return if original_opts[:optional] == true

      # otherwise, validate the presence of a parent id (and type if polymorphic)
      # and that the actual object exists

      validates_presence_of :"#{name}_id"

      if opts[:polymorphic]
        validates_presence_of :"#{name}_type"
        validate :"validate_#{name}_exists"

        define_method "validate_#{name}_exists" do
          return unless send("#{name}_id").present? && send("#{name}_type").present?

          klass = begin
            send("#{name}_type").constantize
          rescue NameError
            nil
          end
          return errors.add(:"#{name}_type", I18n.t('models.core_extensions.not_a_class')) unless klass

          # Check if the parent exists in memory first (for nested attributes)
          return if send(name).present?

          return if klass.and(id: send("#{name}_id")).exists?

          errors.add(:"#{name}", I18n.t('models.core_extensions.does_not_exist'))
        end
      else
        validate :"validate_#{name}_exists"

        define_method "validate_#{name}_exists" do
          return unless send("#{name}_id").present?

          # Check if the parent exists in memory first (for nested attributes)
          return if send(name).present?

          association_class = self.class.reflect_on_association(name.to_sym).klass
          return if association_class.and(id: send("#{name}_id")).exists?

          errors.add(:"#{name}", I18n.t('models.core_extensions.does_not_exist'))
        end
      end
    end

    # Example:
    # has_many_through :followers, class_name: 'Account', through: :follows_as_followee, foreign_key: :follower_id
    # creates:
    # def follower_ids
    #   follows_as_followee.pluck(:follower_id)
    # end
    # def followers
    #   Account.and(:id.in => follower_ids)
    # end
    def has_many_through(name, through:, class_name: nil, foreign_key: nil, conditions: nil)
      class_name_string = class_name || name.to_s.singularize.camelize

      fk = (foreign_key || "#{class_name_string.underscore}_id").to_s

      ids_method = "#{name.to_s.singularize}_ids"
      collection_method = name

      define_method(ids_method) do
        # From the database (criteria), not the association's loaded copy, which still holds a join destroyed in this
        # request: so a join's after_destroy reads the ids without it. An unsaved record's joins are only in memory
        scope = new_record? ? send(through) : send(through).criteria
        scope = scope.and(conditions) if conditions
        scope.pluck(fk)
      end

      define_method(collection_method) do
        # Constantize at runtime instead of at class definition time
        model_class = class_name_string.constantize
        # An unsaved record's join documents are only in memory, so a query wouldn't find them or their targets:
        # read the targets from the built join documents instead (e.g. the design guide's sample event's tags)
        if new_record? && conditions.nil? && (joins = send(through).to_a).any?
          return joins.filter_map { |join| join.send(fk.delete_suffix('_id')) }
        end

        model_class.and(:id.in => send(ids_method))
      end
    end
  end

  def sanitize_fields
    return if flagged_for_destroy?

    CoreExtensions::SANITIZED_FIELDS.each do |field|
      next unless respond_to?(field) && respond_to?("#{field}=")
      next if persisted? && respond_to?("#{field}_changed?") && !send("#{field}_changed?")

      value = send(field)
      next unless value.present?

      # Angle brackets are dropped outright: these values reach Mailgun as %recipient.*% variables,
      # which are substituted into HTML after rendering with no escaping step.
      sanitized_value = EmailHelper.untrusted(Nokogiri::HTML.fragment(value.to_s).text, strip: true).delete('<>').squish
      next if sanitized_value == value.to_s

      send("#{field}=", sanitized_value)
    end
  end

  # Merging victim into this record (Account#merge, Membership#absorb_duplicate!): moves each of victim's has_many rows
  # here, but for those this record already has one like, by a uniqueness validation on the foreign key: moving them
  # would break the unique index behind it, so they stay with victim and go when it's destroyed. This record's row
  # absorbs what it can from victim's first, if its model has absorb_duplicate!
  def absorb_has_many!(victim)
    victim.class.reflect_on_all_associations(:has_many).each do |association|
      klass = association.klass
      if association.options[:as]
        type_key = "#{association.options[:as]}_type"
        id_key = "#{association.options[:as]}_id"
        klass.unscoped.and(type_key => victim.class.name, id_key => victim.id).update_all(id_key => id)
        next
      end

      foreign_key = association.options[:inverse_of] ? "#{association.options[:inverse_of]}_id" : association.foreign_key.to_s
      rows = victim.send(association.name)
      rows.and(:id.nin => absorb_duplicate_rows!(klass, foreign_key, rows)).update_all(foreign_key => id)
    end
  end

  # The ids of rows that this record already has one like, by a uniqueness validation on foreign_key, after this
  # record's row has absorbed each
  def absorb_duplicate_rows!(klass, foreign_key, rows)
    klass.validators.grep(Mongoid::Validatable::UniquenessValidator).flat_map do |validator|
      fields = (validator.attributes + Array(validator.options[:scope])).map { |f| klass.relations[f.to_s]&.foreign_key&.to_s || f.to_s }
      next [] unless fields.include?(foreign_key)

      others = fields - [foreign_key]
      own_rows = klass.and(foreign_key => id)
      own_rows = own_rows.merge(validator.options[:conditions].call) if validator.options[:conditions]
      own_row_ids = own_rows.pluck(:_id, *others).to_h { |row_id, *values| [values, row_id] }

      rows.pluck(:_id, *others).filter_map do |row_id, *values|
        next if validator.options[:allow_nil] && values.any?(&:nil?)
        next unless (own_row_id = own_row_ids[values])

        klass.find(own_row_id).absorb_duplicate!(klass.find(row_id)) if klass.method_defined?(:absorb_duplicate!)
        row_id
      end
    end
  end
end
