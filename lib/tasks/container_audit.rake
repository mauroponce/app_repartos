namespace :containers do
  desc "Revisa duplicados de nombres antes de migrar una copia restaurada"
  task preflight: :environment do
    connection = ActiveRecord::Base.connection
    rows = connection.exec_query(<<~SQL).to_a
      SELECT company_id, lower(regexp_replace(btrim(name), '[[:space:]]+', ' ', 'g')) AS normalized_name,
        array_agg(id ORDER BY id) AS type_ids
      FROM returnable_container_types
      GROUP BY company_id, lower(regexp_replace(btrim(name), '[[:space:]]+', ' ', 'g'))
      HAVING COUNT(*) > 1
    SQL
    puts JSON.pretty_generate(duplicate_container_names: rows)
    abort "Hay nombres de envases duplicados; resolvelos en la copia antes de migrar" if rows.any?
  end

  desc "Audita envases de una empresa sin modificar datos (COMPANY_ID requerido)"
  task audit: :environment do
    company = Company.find(Integer(ENV.fetch("COMPANY_ID"), 10))
    abort "La empresa no usa reparto de agua" unless company.water_delivery?
    findings = ContainerBalances::Audit.new(company: company).call
    puts JSON.pretty_generate(company_id: company.id, findings: findings.map(&:to_h))
    puts "#{findings.length} hallazgos"
  end
end
