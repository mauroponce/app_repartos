# One occurrence is a schedule on one local date. The SQL scopes narrow bulk
# reads; this predicate is the final rule for both generation and projection.
class RecurrenceRules
  def self.schedule_applicable?(schedule, date)
    schedule.active? && !schedule.retired? && schedule.finished_at.nil? && schedule.customer.active? &&
      schedule.weekday == date.cwday && schedule.starts_on <= date &&
      (schedule.ends_on.nil? || schedule.ends_on >= date) &&
      (schedule.operation_kind == "visita_semanal" || schedule.delivery_schedule_items.any?)
  end

  def self.template_applicable?(template, date, skipped: false, stopped_from: nil)
    template.weekday == date.cwday && template.effective_from <= date &&
      (template.effective_until.nil? || template.effective_until >= date) &&
      !skipped && !(stopped_from && stopped_from <= date)
  end
end
