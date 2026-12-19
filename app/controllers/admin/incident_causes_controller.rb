module Admin
  class IncidentCausesController < BaseController
    before_action :set_cause, only: %i[edit update toggle_active move]

    def index
      IncidentCause.seed_defaults_for!(current_company)

      @q = params[:q].to_s.strip
      @category_filter = params[:category].presence_in(IncidentCause::CATEGORIES) || "all"
      @show_inactive = ActiveModel::Type::Boolean.new.cast(params[:show_inactive]) == true
      @filters_active = @q.present? || @category_filter != "all" || @show_inactive

      all_causes = current_company.incident_causes.ordered.to_a
      @all_by_category = all_causes.group_by(&:category)

      @visible_categories = @category_filter == "all" ? IncidentCause::CATEGORIES : [ @category_filter ]
      @causes_by_category = @visible_categories.index_with do |cat|
        list = @all_by_category[cat] || []
        list = list.select(&:active?) unless @show_inactive
        if @q.present?
          needle = normalize_text(@q)
          list = list.select { |c| normalize_text(c.name).include?(needle) }
        end
        list
      end
    end

    def new
      default_cat = params[:category].presence_in(IncidentCause::CATEGORIES) || "visit"
      @cause = current_company.incident_causes.new(category: default_cat, active: true)
      render layout: !turbo_frame_request?
    end

    def create
      @cause = current_company.incident_causes.new(cause_params)
      max_pos = current_company.incident_causes.where(category: @cause.category).maximum(:position)
      @cause.position = (max_pos || -1) + 1

      if @cause.save
        redirect_to admin_incident_causes_path(show_inactive: @cause.active? ? nil : "1"),
          notice: "Causa guardada."
      else
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def edit
      render layout: !turbo_frame_request?
    end

    def update
      old_category = @cause.category
      @cause.assign_attributes(cause_params)

      if @cause.category != old_category && IncidentCause::CATEGORIES.include?(@cause.category)
        max_pos = current_company.incident_causes.where(category: @cause.category).maximum(:position)
        @cause.position = (max_pos || -1) + 1
      end

      if @cause.save
        redirect_to admin_incident_causes_path(show_inactive: @cause.active? ? nil : "1"),
          notice: "Causa actualizada."
      else
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def toggle_active
      @cause.update!(active: !@cause.active?)
      show_inactive = @cause.active? ? params[:show_inactive] : "1"
      msg = @cause.active? ? "Causa activada." : "Causa desactivada. El historial se conserva."

      redirect_to admin_incident_causes_path(
        category: params[:category].presence,
        q: params[:q].presence,
        show_inactive: show_inactive
      ), notice: msg
    end

    def move
      direction = params[:direction].to_s
      siblings = current_company.incident_causes.where(category: @cause.category).ordered.to_a
      idx = siblings.index { |c| c.id == @cause.id }

      if idx
        target_idx = direction == "up" ? idx - 1 : idx + 1
        if target_idx.between?(0, siblings.size - 1)
          siblings[idx], siblings[target_idx] = siblings[target_idx], siblings[idx]
          ActiveRecord::Base.transaction do
            siblings.each_with_index do |item, new_pos|
              item.update_column(:position, new_pos) if item.position != new_pos
            end
          end
        end
      end

      redirect_to admin_incident_causes_path(
        category: params[:category].presence,
        q: params[:q].presence,
        show_inactive: params[:show_inactive].presence
      )
    end

    def preview
      IncidentCause.seed_defaults_for!(current_company)
      @active_by_category = current_company.incident_causes.active.ordered.to_a.group_by(&:category)
      render layout: !turbo_frame_request?
    end

    private

    def set_cause
      @cause = current_company.incident_causes.find(params[:id])
    end

    def cause_params
      params.require(:incident_cause).permit(:name, :category, :default_urgent, :requires_notes, :active)
    end

    def normalize_text(str)
      ActiveSupport::Inflector.transliterate(str.to_s).downcase.strip
    end
  end
end
