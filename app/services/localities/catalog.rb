require "json"

module Localities
  # Catálogo geográfico oficial (Georef AR) versionado en el repo.
  class Catalog
    DATA_PATH = Rails.root.join("db/data/ar_localities.json")

    # Código INDEC de Georef -> ISO 3166-2:AR
    PROVINCE_ISO = {
      "02" => "AR-C", "06" => "AR-B", "10" => "AR-K", "14" => "AR-X", "18" => "AR-W",
      "22" => "AR-H", "26" => "AR-U", "30" => "AR-E", "34" => "AR-P", "38" => "AR-Y",
      "42" => "AR-L", "46" => "AR-F", "50" => "AR-M", "54" => "AR-N", "58" => "AR-Q",
      "62" => "AR-R", "66" => "AR-A", "70" => "AR-J", "74" => "AR-D", "78" => "AR-Z",
      "82" => "AR-S", "86" => "AR-G", "90" => "AR-T", "94" => "AR-V"
    }.freeze

    # Nombres de uso operativo (Georef usa el nombre constitucional completo)
    PROVINCE_NAME_OVERRIDES = {
      "94" => "Tierra del Fuego"
    }.freeze

    def self.from_georef(items)
      items.map do |item|
        province_id = item.dig("provincia", "id")
        {
          "georef_id" => item.fetch("id"),
          "province_code" => PROVINCE_ISO.fetch(province_id),
          "province_name" => PROVINCE_NAME_OVERRIDES.fetch(province_id, item.dig("provincia", "nombre")),
          "department_name" => item.dig("departamento", "nombre"),
          "name" => item.fetch("nombre"),
          "latitude" => item.dig("centroide", "lat")&.round(6),
          "longitude" => item.dig("centroide", "lon")&.round(6)
        }
      end.sort_by { |e| e["georef_id"] }
    end

    def self.write(entries, path: DATA_PATH)
      lines = entries.map { |e| "  #{JSON.generate(e)}" }
      File.write(path, "[\n#{lines.join(",\n")}\n]\n")
    end

    def self.load!(path: DATA_PATH)
      new(JSON.parse(File.read(path))).load!
    end

    def initialize(entries)
      @entries = entries
    end

    def load!
      now = Time.current
      reconciled = reconcile_legacy_rows

      records = @entries.map do |e|
        {
          georef_id: e.fetch("georef_id"),
          province_code: e.fetch("province_code"),
          province_name: e.fetch("province_name"),
          department_name: e["department_name"],
          name: e.fetch("name"),
          normalized_name: Locality.normalize_text(e.fetch("name")),
          latitude: e["latitude"],
          longitude: e["longitude"],
          created_at: now,
          updated_at: now
        }
      end

      Locality.transaction do
        records.each_slice(1000) do |slice|
          Locality.upsert_all(slice, unique_by: :georef_id, update_only: %i[province_code province_name department_name name normalized_name latitude longitude])
        end
      end

      removed, kept = purge_obsolete
      Locality.refresh_ambiguity!

      { total: Locality.count, provinces: Locality.provinces_list.size, reconciled: reconciled, removed: removed, kept: kept }
    end

    private

    # Filas cargadas antes de Georef (sin georef_id): se les asigna el id oficial
    # cuando hay una única coincidencia por provincia + nombre, preservando FKs.
    def reconcile_legacy_rows
      index = @entries.group_by { |e| [ e["province_code"], Locality.normalize_text(e["name"]) ] }
      taken = Locality.where.not(georef_id: nil).pluck(:georef_id).to_set
      count = 0

      Locality.where(georef_id: nil).find_each do |loc|
        candidates = index[[ loc.province_code, loc.normalized_name ]]
        next unless candidates&.size == 1
        next if taken.include?(candidates.first["georef_id"])

        loc.update_columns(georef_id: candidates.first["georef_id"])
        taken << candidates.first["georef_id"]
        count += 1
      end
      count
    end

    def purge_obsolete
      obsolete = Locality.where(georef_id: nil).or(Locality.where.not(georef_id: @entries.map { |e| e["georef_id"] }))
      in_use = obsolete.where(id: Customer.select(:locality_id))
        .or(obsolete.where(id: Company.select(:depot_locality_id)))
        .or(obsolete.where(id: CustomerImportRow.select(:locality_id)))
      kept = in_use.count
      removed = obsolete.where.not(id: in_use.select(:id)).delete_all
      [ removed, kept ]
    end
  end
end
