module DirectUploads
  class CreateBlob
    class InvalidUpload < StandardError; end

    def initialize(company:, user:, attributes:, allowed_content_types:, max_file_size:, error_message:)
      @company = company
      @user = user
      @attributes = attributes.to_h.symbolize_keys
      @allowed_content_types = allowed_content_types
      @max_file_size = max_file_size
      @error_message = error_message
    end

    def call
      byte_size = ActiveModel::Type::Integer.new.cast(@attributes[:byte_size])
      unless @attributes[:filename].present? &&
          @allowed_content_types.include?(@attributes[:content_type]) &&
          byte_size&.between?(1, @max_file_size) &&
          @attributes[:checksum].present?
        raise InvalidUpload, @error_message
      end

      ActiveStorage::Blob.create_before_direct_upload!(
        **@attributes.merge(
          byte_size: byte_size,
          service_name: Rails.env.test? ? "test" : "cloudflare_r2",
          metadata: {
            rutahoy_company_id: @company.id,
            rutahoy_uploaded_by_id: @user.id
          }
        )
      )
    end
  end
end
