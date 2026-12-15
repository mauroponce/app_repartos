# Executed in a disposable PostgreSQL 18 database by queue_smoke.sh.
abort "Disposable DB required" unless ENV["RUTAHOY_DISPOSABLE_DB"] == "1" &&
  ActiveRecord::Base.connection_db_config.database.include?("_prod_smoke_")

class QueueSmokeJob < ApplicationJob
  def perform(_marker)
  end
end

class QueueLimitedSmokeJob < ApplicationJob
  limits_concurrency to: 1, key: ->(_marker) { "unified-queue-smoke" }, duration: 5.minutes

  def perform(_marker)
  end
end

case ENV.fetch("SMOKE_PHASE")
when "seed"
  before = SolidQueue::Job.count
  ApplicationRecord.transaction do
    QueueSmokeJob.set(wait: 2.hours).perform_later("rolled-back")
    raise ActiveRecord::Rollback
  end
  abort "Rollback left a job" unless SolidQueue::Job.count == before
  job = QueueSmokeJob.set(wait: 2.hours).perform_later("persisted")
  abort "Commit did not enqueue" unless SolidQueue::Job.count == before + 1
  first_limited = QueueLimitedSmokeJob.perform_later("first")
  second_limited = QueueLimitedSmokeJob.perform_later("second")
  abort "Concurrency limit did not block the second job" unless
    SolidQueue::ReadyExecution.exists?(job_id: SolidQueue::Job.find_by!(active_job_id: first_limited.job_id).id) &&
    SolidQueue::BlockedExecution.exists?(job_id: SolidQueue::Job.find_by!(active_job_id: second_limited.job_id).id)
  File.write(ENV.fetch("SMOKE_STATE"), job.job_id)
when "check"
  id = File.read(ENV.fetch("SMOKE_STATE")).strip
  abort "Job disappeared after worker restart" unless SolidQueue::Job.exists?(active_job_id: id)
  abort "Recurring tasks missing" unless SolidQueue::RecurringTask.count.positive?
  puts "Solid Queue persisted job and recurring tasks: OK"
else
  abort "Unknown phase"
end
