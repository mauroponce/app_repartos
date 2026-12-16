namespace :localities do
  desc "Descarga el catálogo oficial de localidades desde Georef AR y lo guarda en db/data/ar_localities.json"
  task fetch: :environment do
    require "net/http"
    require "json"

    uri = URI("https://apis.datos.gob.ar/georef/api/localidades")
    uri.query = URI.encode_www_form(
      max: 5000,
      campos: "id,nombre,provincia.id,provincia.nombre,departamento.nombre,centroide",
      orden: "id"
    )

    response = Net::HTTP.get_response(uri)
    abort "Georef respondió #{response.code}: #{response.body.to_s.first(200)}" unless response.is_a?(Net::HTTPSuccess)

    payload = JSON.parse(response.body)
    entries = Localities::Catalog.from_georef(payload.fetch("localidades"))
    abort "Georef devolvió un catálogo incompleto (#{entries.size} localidades)" if entries.size < payload.fetch("total").to_i

    Localities::Catalog.write(entries)
    puts "#{entries.size} localidades guardadas en #{Localities::Catalog::DATA_PATH.relative_path_from(Rails.root)}"
  end

  desc "Carga/actualiza la tabla localities desde db/data/ar_localities.json (idempotente)"
  task load: :environment do
    result = Localities::Catalog.load!
    puts "  -> #{result[:total]} localidades en #{result[:provinces]} provincias " \
         "(#{result[:reconciled]} reconciliadas, #{result[:removed]} obsoletas eliminadas, #{result[:kept]} obsoletas en uso conservadas)."
  end
end
