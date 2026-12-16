Dandelion::App.helpers do
  # An activity form's params, less its space and slot for those the schedule route doesn't let schedule
  def tactivity_params(timetable)
    tactivity_params = (params[:tactivity] || {}).dup
    unless gathering_admin? || timetable.scheduling_by_all
      tactivity_params.delete(:space_id)
      tactivity_params.delete(:tslot_id)
    end
    mass_assigning(tactivity_params, Tactivity)
  end

  # Whether the viewer, in @gathering, sees a member's phone, dietary requirements or location (Membership::SHARED_DETAILS):
  # when the account's privacy shows it to them anyway (viewable?; dietary requirements have no privacy setting, so are
  # shown only to the account and site admins), or when the member chose to share it in this gathering with its admins
  # or everyone in it (Membership#shares?). membership is nil for someone on a shift who's left the gathering
  def gathering_member_detail_shown?(account, membership, detail)
    return true if detail.to_s == 'dietary_requirements' ? own_account?(account) || admin? : viewable?(account, detail)

    membership ? membership.shares?(detail, gathering_admin: gathering_admin?) : false
  end

  # The account ids of memberships whose member shares detail with the viewer in @gathering (Membership#shares?)
  def gathering_account_ids_sharing(memberships, detail)
    memberships.and(:"#{detail}_shared_with".in => Membership.shared_with_levels(gathering_admin?)).pluck(:account_id)
  end

  # The memberships whose dietary requirements the viewer sees (gathering_member_detail_shown?), chosen in the query
  def gathering_dietary_requirements_memberships(memberships)
    memberships = memberships.and(:account_id.in => Account.and(:id.in => memberships.pluck(:account_id), :dietary_requirements.ne => nil).pluck(:id))
    admin? ? memberships : memberships.and(:account_id.in => gathering_account_ids_sharing(memberships, :dietary_requirements) + [current_account.id])
  end

  # The accounts of memberships the members map shows the viewer: those whose location is public, the viewer's own,
  # and those who share theirs in the gathering with the viewer (Account.location_shown_to)
  def gathering_map_accounts(memberships)
    Account.and(:id.in => memberships.pluck(:account_id), :coordinates.ne => nil).location_shown_to(current_account, also: gathering_account_ids_sharing(memberships, :location))
  end

  # The members table's columns (gatherings/members, details), in order: each row's cell partial (membership_row/), its
  # header and th attributes, and a footer: block for what the footer shows under it
  def membership_columns
    @membership_columns ||= begin
      gathering = @gathering
      paid_shown = gathering_admin? || !gathering.hide_paid
      paid_total = lambda do
        "#{m gathering.memberships.pluck(:paid).compact.sum, gathering.currency} #{t('helpers.gatherings_helper.processed_via_dandelion', amount: m(gathering.processed_via_dandelion, gathering.currency))}"
      end
      columns = [
        { name: 'name', th: { style: 'width: 1px' } },
        { name: 'following' },
        { name: 'proposed_by' },
        { name: 'accepted_at' },
        ({ name: 'suggested_magic_number' } if gathering.democratic_threshold),
        ({ name: 'tickets' } if gathering.any_events?),
        ({ name: 'choices' } if gathering.enable_contributions),
        ({ name: 'requested_contribution' } if gathering.enable_contributions && paid_shown),
        ({ name: 'paid', footer: paid_total } if gathering.enable_contributions && paid_shown),
        ({ name: 'shifts' } if gathering.rotas_shown?),
        ({ name: 'invitations' } if gathering_admin? || !gathering.hide_invitations),
        ({ name: 'actions', header: '' } if gathering_admin?)
      ]
      columns.compact.map { |column| { header: column[:header] || t("helpers.gatherings_helper.columns.#{column[:name]}"), th: {} }.merge(column) }
    end
  end
end
