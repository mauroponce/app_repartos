class CustomerLookup
  MAX_RESULTS = 8

  def self.scope(company:, query:, active_only: false)
    query = query.to_s.strip.first(120)
    rows = company.customers
    rows = rows.active if active_only
    return rows if query.blank?
    rows.search(query)
  end

  def self.results(company:, query:, active_only: false)
    return [] if query.to_s.strip.length < 2
    scope(company: company, query: query, active_only: active_only).order(:name, :id).limit(MAX_RESULTS).to_a
  end
end
