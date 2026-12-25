# Pages shared between an organisation, an activity, a local group and an event (discount codes, mailers, the account
# forms) say which one they're for with organisation_id, activity_id, local_group_id or event_id. The first of those
# given, in that order, names the owner, even when its record isn't found
Dandelion::App.helpers do
  def owner_kind_from_params
    %i[organisation activity local_group event].find { |kind| params[:"#{kind}_id"] }
  end

  # The owner, which is also set as @organisation, @activity, @local_group or @event; nil when none is named or the one
  # named isn't found
  def owner_from_params
    return unless (kind = owner_kind_from_params)

    instance_variable_set(:"@#{kind}", kind.to_s.camelize.constantize.find(params[:"#{kind}_id"]))
  end

  # The owner, for pages only its admins see: 404 when the one named isn't found, and away from the page for anyone
  # who isn't its admin, or when none is named. Sets @scope, the query string naming it, for the page's links
  def owner_admins_only!
    kind = owner_kind_from_params || kick!
    owner = owner_from_params || not_found
    @scope = "#{kind}_id=#{owner.id}"
    send(:"#{kind}_admins_only!")
    owner
  end
end
