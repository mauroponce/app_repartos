class RoutingCacheEntry < ApplicationRecord
  include TenantIntegrity
  validates :kind, inclusion: { in: %w[matrix solution geometry] }
  validates :input_digest, format: { with: /\A[0-9a-f]{64}\z/ }, uniqueness: { scope: %i[company_id kind] }

  # Session advisory locks coalesce misses without keeping an open transaction
  # during OSRM HTTP calls. PostgreSQL releases these locks on disconnect.
  def self.fetch(company:, kind:, key:)
    scope = where(company: company, kind: kind, input_digest: key)
    entry = scope.first
    unless entry
      lock_key = Digest::SHA256.hexdigest([ company.id, kind, key ].join(":"))[0, 16].to_i(16)
      lock_key -= 2**64 if lock_key >= 2**63
      bind = ActiveRecord::Relation::QueryAttribute.new("lock_key", lock_key, ActiveRecord::Type::Integer.new(limit: 8))
      acquired = false
      begin
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 45
        until acquired
          acquired = connection.exec_query("SELECT pg_try_advisory_lock($1) AS locked", "Routing cache lock", [ bind ]).first.fetch("locked")
          break if acquired || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
          sleep 0.1
        end
        entry = uncached { scope.first }
        unless entry
          data = yield
          insert_all([ { company_id: company.id, kind: kind, input_digest: key, data: data, last_used_at: Time.current,
            created_at: Time.current, updated_at: Time.current } ], unique_by: :unique_routing_cache_entry)
          entry = uncached { scope.first! }
        end
      ensure
        connection.exec_query("SELECT pg_advisory_unlock($1)", "Routing cache unlock", [ bind ]) if acquired
      end
    end
    entry.update_columns(last_used_at: Time.current) if entry.last_used_at < 1.day.ago
    entry.data.deep_symbolize_keys
  end
end
