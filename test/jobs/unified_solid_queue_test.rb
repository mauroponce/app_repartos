require "test_helper"

class UnifiedSolidQueueTest < ActiveSupport::TestCase
  class ProbeJob < ApplicationJob
    self.queue_adapter = :solid_queue

    def perform(_marker)
    end
  end

  test "Solid Queue shares the application connection and a rollback cannot leave an executable job" do
    assert_same ApplicationRecord.connection_pool, SolidQueue::Record.connection_pool
    marker = SecureRandom.uuid

    ApplicationRecord.transaction do
      ProbeJob.perform_later(marker)
      raise ActiveRecord::Rollback
    end

    assert_not SolidQueue::Job.where(class_name: ProbeJob.name).where("arguments LIKE ?", "%#{marker}%").exists?
  end

  test "all operational queue tables live in the same database" do
    connection = ApplicationRecord.connection
    assert_equal 13, connection.tables.grep(/\Asolid_queue_/).size
    assert connection.foreign_keys(:solid_queue_ready_executions).any? { |key| key.to_table == "solid_queue_jobs" }
  end
end
