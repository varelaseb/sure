class GoalsController < ApplicationController
  before_action :require_preview_features!
  before_action :set_goal, only: %i[show edit update destroy move celebrate_payoff celebrate_quarter pause resume complete archive unarchive reopen consume record_consumption]

  FUNDABLE_TYPES = Goal::FUNDABLE_ACCOUNT_TYPES
  rescue_from ActiveRecord::RecordNotFound, with: :goal_not_found

  def index
    family = Current.family
    all_goals = Goal.prepared_for(family, scope: family.goals.includes(debt_account: :accountable))
    @payoff_plan = Goal::PayoffPlan.new(family)
    all_goals.each { |goal| goal.payoff_plan = @payoff_plan if goal.debt? }

    # The road: active goals in the family's order (goals spec #goals-list).
    @order = Goal::Order.new(family)
    prepared = all_goals.index_by(&:id)
    @ordered_goals = @order.goals.filter_map { |goal| prepared[goal.id] }
    @paused_goals = all_goals.select(&:paused?)
    @completed_goals = all_goals.select(&:completed?).sort_by { |goal| goal.completed_at || goal.updated_at }.reverse
    @archived_goals = all_goals.select(&:archived?)

    @debt_free_in = @payoff_plan.debt_free_in if @ordered_goals.any?(&:debt?)
    @payoff_moment = Goal::PayoffMoment.due(@ordered_goals, @payoff_plan)
    # Each quarter of the way to zero is celebrated until a card records it as
    # shown (celebrate_quarter).
    @quarters_to_celebrate = @ordered_goals.select(&:debt?).each_with_object({}) do |goal, celebrating|
      quarter = goal.uncelebrated_quarter
      celebrating[goal.id] = quarter if quarter
    end
    @moved_goal_id = flash[:moved_goal_id]

    @can_add_goal = linkable_accounts_for_new.any? || debt_accounts_for_new.any?
    @any_pending_pledge = @ordered_goals.any? { |g| g.open_pledges.any? }
    @breadcrumbs = plan_breadcrumb_prefix + [ [ t("goals.index.title"), nil ] ]
  end

  # Moves a goal one place up or down the family's order (goals spec
  # #goals-reorder). The redirect lands on the page it came from, so Turbo
  # morphs the road in place.
  def move
    order = Goal::Order.new(Current.family)
    moved = params[:direction] == "up" ? order.move_up(@goal) : order.move_down(@goal)
    flash[:moved_goal_id] = @goal.id if moved
    redirect_to goals_path, status: :see_other
  end

  # Records the payoff moment as shown (goals spec #payoff-moment); the moment
  # calls it once it is on screen, so a prefetch of Goals never spends it.
  def celebrate_payoff
    @goal.celebrate_payoff!
    head :no_content
  end

  # Records a debt goal's quarter celebration as shown (goals spec
  # #quarter-milestones); the card calls it once it plays, as the payoff
  # moment does.
  def celebrate_quarter
    @goal.celebrate_quarter!
    head :no_content
  end

  # Sets the family's debt strategy (goals spec #debt-strategy).
  def debt_strategy
    strategy = params[:debt_strategy].to_s
    return head(:unprocessable_entity) unless Goal::Order::DEBT_STRATEGIES.include?(strategy)

    Goal::Order.new(Current.family).debt_strategy = strategy
    redirect_to goals_path, status: :see_other
  end

  def show
    return show_debt_goal if @goal.debt?

    @open_pledges = @goal.open_pledges.reverse_chronological.to_a
    @unattributed_outflows = withdrawal_detector.unattributed_outflows.to_a
    @breadcrumbs = plan_breadcrumb_prefix + [
      [ t("goals.index.title"), goals_path ],
      [ @goal.name, nil ]
    ]
  end

  def new
    @goal = Current.family.goals.new(
      color: Goal::COLORS.sample,
      currency: Current.family.primary_currency_code
    )
    @debt_goal = Current.family.goals.new(goal_type: "debt")
    @chosen_type = nil
    prepare_new
  end

  def create
    return create_debt_goal if params.dig(:goal, :goal_type) == "debt"

    @goal = Current.family.goals.new(goal_params)
    accounts = lookup_accounts(params.dig(:goal, :account_ids))
    # The family currency is what the form shows next to the target.
    @goal.currency = Current.family.primary_currency_code if @goal.currency.blank?

    allocations = submitted_allocations
    Goal.transaction do
      accounts.each { |a| @goal.goal_accounts.build(account: a, allocated_amount: allocations[a.id.to_s]) }
      @goal.save!
    end

    flash[:notice] = t(".success")
    respond_to do |format|
      format.html { redirect_to goal_path(@goal) }
      format.turbo_stream do
        render turbo_stream: turbo_stream.action(:redirect, goal_path(@goal))
      end
    end
  rescue ActiveRecord::RecordInvalid
    @debt_goal = Current.family.goals.new(goal_type: "debt")
    @chosen_type = "savings"
    prepare_new
    # From the in-memory links, not `pluck`: nothing is persisted on a failed
    # create, so a query would come back empty and every box the user ticked
    # would render unchecked. The amounts survived — the form reads those off
    # the same built records — so the user was left staring at an error telling
    # them to enter an amount, on a form whose accounts had silently cleared.
    @currently_linked_account_ids = @goal.goal_accounts.map { |ga| ga.account_id.to_s }
    render :new, status: :unprocessable_entity
  end

  def edit
    @linkable_accounts = linkable_accounts_for_new
    @pooled_allocations = Goal.pooled_allocations_for(Current.family)
    @currently_linked_account_ids = @goal.goal_accounts.pluck(:account_id).map(&:to_s)
  end

  def update
    return update_debt_goal if @goal.debt?

    account_ids = params.dig(:goal, :account_ids)
    accounts_supplied = !account_ids.nil?
    accounts = accounts_supplied ? lookup_accounts(account_ids) : []

    if accounts_supplied && accounts.empty?
      @goal.errors.add(:base, :at_least_one_linked_account_required)
      @linkable_accounts = linkable_accounts_for_new
      @pooled_allocations = Goal.pooled_allocations_for(Current.family)
      @currently_linked_account_ids = @goal.goal_accounts.pluck(:account_id).map(&:to_s)
      render :edit, status: :unprocessable_entity
      return
    end

    # Assign first, sync the links, then persist once. Saving the attributes
    # up front ran `must_have_at_least_one_linked_account` against the goal's
    # OLD links, so a goal orphaned by account deletion (Account has_many
    # :goal_accounts, dependent: :destroy) could never be edited back to
    # health: the save raised before the submitted accounts were attached.
    # One save over the fully-assembled goal validates what the user actually
    # submitted.
    Goal.transaction do
      @goal.assign_attributes(goal_update_params)
      if accounts_supplied
        @goal.sync_linked_accounts!(accounts, user: Current.user, allocations: submitted_allocations)
      else
        @goal.save!
      end
    end

    flash[:notice] = t(".success")
    respond_to do |format|
      format.html { redirect_to goal_path(@goal) }
      format.turbo_stream do
        render turbo_stream: turbo_stream.action(:redirect, goal_path(@goal))
      end
    end
  rescue ActiveRecord::RecordInvalid
    @linkable_accounts = linkable_accounts_for_new
    @pooled_allocations = Goal.pooled_allocations_for(Current.family)
    @currently_linked_account_ids = @goal.goal_accounts.pluck(:account_id).map(&:to_s)
    render :edit, status: :unprocessable_entity
  end

  # Deletable from any state. Destroying a goal cascades only to its own
  # goal_accounts / goal_pledges — and GoalPledge#clear_matched_transaction_extra
  # unstamps the pledge id it wrote onto a matched transaction. No account,
  # balance, entry or transaction is removed, so the archive-first gate this
  # used to enforce bought no safety; it only hid the action behind a two-step
  # flow no other Sure resource requires.
  def destroy
    @goal.destroy!
    redirect_to goals_path, notice: t(".success")
  end

  def pause
    perform_transition!(:pause)
  end

  def resume
    perform_transition!(:resume)
  end

  def complete
    perform_transition!(:complete)
  end

  def archive
    perform_transition!(:archive)
  end

  def unarchive
    perform_transition!(:unarchive)
  end

  # Renders the dialog. The write lives in its own action below.
  def consume
    @consumption_accounts = eligible_consumption_accounts
  end

  def record_consumption
    txn = consumption_transaction
    amount = txn ? @goal.convert_money!(txn.entry.amount_money, date: txn.entry.date).amount : params[:amount].to_d

    @goal.consume!(amount, account: consumption_account(txn), transaction: txn)
    redirect_to goal_path(@goal),
                notice: t("goals.consume.success", amount: Money.new(amount, @goal.currency).format)
  rescue Money::ConversionError
    redirect_to goal_path(@goal), alert: t("goals.consume.errors.missing_exchange_rate")
  rescue Goal::ConsumptionRefused => e
    redirect_to goal_path(@goal), alert: t("goals.consume.errors.#{e.reason}")
  rescue ActiveRecord::RecordInvalid => e
    redirect_to goal_path(@goal), alert: e.record.errors.full_messages.to_sentence
  end

  def reopen
    perform_transition!(:reopen)
  end

  helper_method :eligible_consumption_accounts

  private
    # A debt goal's page: its payoff projection month by month and the extra
    # amount a month being tried, which a GET carries so trying it saves
    # nothing (goals spec #goals-debt-detail, #goals-extra).
    def show_debt_goal
      @goal.payoff_plan = Goal::PayoffPlan.new(Current.family)
      @trial = Goal::PayoffTrial.new(@goal, params[:extra])
      @breadcrumbs = plan_breadcrumb_prefix + [
        [ t("goals.index.title"), goals_path ],
        [ @goal.name, nil ]
      ]
      render :show_debt
    end

    # A debt goal asks for the debt and the target month alone (goals spec
    # #goals-new-debt); it joins Goals last.
    def create_debt_goal
      debt_params = params.require(:goal).permit(:debt_account_id, :target_month)
      @debt_goal = Current.family.goals.new(
        goal_type: "debt",
        debt_account: debt_accounts_for_new.find { |account| account.id.to_s == debt_params[:debt_account_id].to_s },
        target_date: parse_target_month(debt_params[:target_month])
      )

      if @debt_goal.save
        flash[:notice] = t(".success")
        respond_to do |format|
          format.html { redirect_to goals_path }
          format.turbo_stream { render turbo_stream: turbo_stream.action(:redirect, goals_path) }
        end
      else
        @goal = Current.family.goals.new(color: Goal::COLORS.sample, currency: Current.family.primary_currency_code)
        @chosen_type = "debt"
        prepare_new
        render :new, status: :unprocessable_entity
      end
    end

    # A debt goal's edit changes its name and target month only; what it
    # started at stays locked.
    def update_debt_goal
      debt_params = params.require(:goal).permit(:name, :target_month)
      @goal.name = debt_params[:name] if debt_params.key?(:name)
      @goal.target_date = parse_target_month(debt_params[:target_month]) if debt_params.key?(:target_month)

      if @goal.save
        flash[:notice] = t(".success")
        respond_to do |format|
          format.html { redirect_to goal_path(@goal) }
          format.turbo_stream { render turbo_stream: turbo_stream.action(:redirect, goal_path(@goal)) }
        end
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def parse_target_month(value)
      Date.strptime(value.to_s, "%Y-%m").end_of_month
    rescue Date::Error
      nil
    end

    def prepare_new
      @linkable_accounts = linkable_accounts_for_new
      @debt_accounts = debt_accounts_for_new
      @currently_linked_account_ids = []
      @pooled_allocations = Goal.pooled_allocations_for(Current.family)
      @breadcrumbs = plan_breadcrumb_prefix + [
        [ t("goals.index.title"), goals_path ],
        [ t("goals.new.heading"), nil ]
      ]
    end

    def set_goal
      @goal = Current.family.goals
                             .includes(:open_pledges, linked_accounts: :account_providers)
                             .find(params[:id])
    end

    def goal_not_found
      redirect_to goals_path, alert: t("goals.errors.not_found")
    end

    def goal_params
      params.require(:goal).permit(:name, :target_amount, :target_date, :color, :icon, :notes, :kind, :target_mode, :target_months, :progress_basis)
    end

    def goal_update_params
      params.require(:goal).permit(:name, :target_amount, :target_date, :color, :icon, :notes, :kind, :target_mode, :target_months, :progress_basis)
    end

    def lookup_accounts(ids)
      return [] if ids.blank?

      ids = Array(ids).reject(&:blank?)
      Current.user.accessible_accounts.where(accountable_type: FUNDABLE_TYPES).visible.where(id: ids).to_a
    end

    def linkable_accounts_for_new
      @linkable_accounts_for_new ||= Current.user.accessible_accounts.where(accountable_type: FUNDABLE_TYPES).visible.alphabetically.to_a
    end

    # Loans and credit cards owing something with no live goal on them: what a
    # new debt goal can pay down.
    def debt_accounts_for_new
      @debt_accounts_for_new ||= Current.user.accessible_accounts
        .where(accountable_type: Goal::Debt::DEBT_ACCOUNT_TYPES).visible
        .where("accounts.balance > 0")
        .where.not(id: Current.family.goals.debt.where(state: %w[active paused]).select(:debt_account_id))
        .alphabetically.to_a
    end

    # { account_id_string => amount_string_or_nil } from goal[allocations].
    # A blank amount means "dedicate the whole balance" (NULL allocated_amount).
    def submitted_allocations
      raw = params.dig(:goal, :allocations)
      return {} if raw.blank?

      hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
      hash.each_with_object({}) do |(account_id, amount), memo|
        memo[account_id.to_s] = amount.to_s.strip.presence
      end
    end

    # A blank id means "the goal has one link, use it" and the model decides
    # whether that is true. An id that resolves to nothing is refused here
    # rather than falling back to nil: on a single-link goal, nil would consume
    # from that link and the user would see a spend recorded against an account
    # they did not name.
    # Attributing a detected outflow: the transaction says both how much and
    # from where, so neither is taken from the form.
    def consumption_transaction
      return nil if params[:transaction_id].blank?

      withdrawal_detector.unattributed_outflows(limit: 50)
                         .find_by(entryable_id: params[:transaction_id])
                         &.entryable ||
        raise(Goal::ConsumptionRefused.new(:transaction_not_found))
    end

    # The goal's links narrowed to what the VIEWER may see. A goal can be
    # backed by a private account, and every half of that leak matters: the
    # dialog would name an account the reader is not allowed to know exists,
    # the outflow panel would list its transactions, and a POST would reduce
    # its earmark — the figures moving afterwards saying how much was in it.
    def eligible_consumption_accounts
      @eligible_consumption_accounts ||= begin
        linked = @goal.linked_accounts
        visible_ids = Current.user.accessible_accounts.where(id: linked.map(&:id)).pluck(:id).to_set
        linked.select { |account| visible_ids.include?(account.id) }
      end
    end

    def withdrawal_detector
      Goal::WithdrawalDetector.new(@goal, accounts: eligible_consumption_accounts)
    end

    def consumption_account(txn = nil)
      eligible = eligible_consumption_accounts
      raise Goal::ConsumptionRefused.new(:account_not_linked) if eligible.empty?

      # An attributed outflow names its own account; a typed spend names one
      # only when the goal has a choice to offer.
      account_id = txn ? txn.entry.account_id : params[:account_id]

      if account_id.present?
        return eligible.find { |account| account.id.to_s == account_id.to_s } ||
          raise(Goal::ConsumptionRefused.new(:account_not_linked))
      end

      # Named explicitly even when the goal has several links, because the one
      # the viewer can reach is not necessarily the one the model would pick on
      # its own. With more than one eligible link it stays nil, and the model
      # refuses rather than guessing.
      eligible.size == 1 ? eligible.first : nil
    end

    def perform_transition!(event)
      unless @goal.aasm.may_fire_event?(event)
        redirect_to goal_path(@goal), alert: t(".invalid_transition")
        return
      end

      # AASM's bang event returns false — it does NOT raise — when the save
      # that persists the new state fails validation. The return value used to
      # be discarded, so an invalid goal (e.g. orphaned by account deletion)
      # flashed "Goal archived." while the state never moved. Surface the
      # validation error instead of claiming success.
      unless @goal.public_send("#{event}!")
        redirect_to goal_path(@goal),
                    alert: @goal.errors.full_messages.to_sentence.presence || t(".invalid_transition")
        return
      end

      respond_to do |format|
        format.html { redirect_to goal_path(@goal), notice: t(".success") }
        format.turbo_stream do
          render turbo_stream: turbo_stream.action(:redirect, goal_path(@goal))
        end
      end
    end
end
