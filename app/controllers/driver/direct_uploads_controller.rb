module Driver
  class DirectUploadsController < BaseController
    include ActiveStorage::SetCurrent

    def create
      blob = DirectUploads::CreateBlob.new(
        company: current_company,
        user: current_user,
        attributes: params.expect(blob: %i[filename content_type byte_size checksum]),
        allowed_content_types: StopEvidence::ALLOWED_CONTENT_TYPES,
        max_file_size: StopEvidence::MAX_FILE_SIZE,
        error_message: "El archivo debe ser una foto o PDF de hasta 10 MB."
      ).call
      render json: blob.as_json(root: false, methods: :signed_id).merge(
        direct_upload: {
          url: blob.service_url_for_direct_upload,
          headers: blob.service_headers_for_direct_upload
        }
      )
    rescue DirectUploads::CreateBlob::InvalidUpload => e
      render json: { error: e.message }, status: :unprocessable_entity
    end
  end
end
