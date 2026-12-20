module Driver
  class DirectUploadsController < BaseController
    include ActiveStorage::SetCurrent

    def create
      attributes = params.expect(blob: %i[filename content_type byte_size checksum])
        .to_h
        .symbolize_keys
      byte_size = ActiveModel::Type::Integer.new.cast(attributes[:byte_size])

      unless attributes[:filename].present? &&
          StopEvidence::ALLOWED_CONTENT_TYPES.include?(attributes[:content_type]) &&
          byte_size&.between?(1, StopEvidence::MAX_FILE_SIZE) &&
          attributes[:checksum].present?
        render json: { error: "El archivo debe ser una foto o PDF de hasta 10 MB." }, status: :unprocessable_entity
        return
      end

      blob = ActiveStorage::Blob.create_before_direct_upload!(
        **attributes.merge(
          byte_size: byte_size,
          service_name: Rails.env.test? ? "test" : "cloudflare_r2",
          metadata: {
            rutahoy_company_id: current_company.id,
            rutahoy_uploaded_by_id: current_user.id
          }
        )
      )
      render json: blob.as_json(root: false, methods: :signed_id).merge(
        direct_upload: {
          url: blob.service_url_for_direct_upload,
          headers: blob.service_headers_for_direct_upload
        }
      )
    end
  end
end
