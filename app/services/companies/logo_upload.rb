module Companies
  class LogoUpload
    MAX_BYTES = 5.megabytes
    MAX_DIMENSION = 4096
    MIME_TYPES = { "image/png" => "png", "image/jpeg" => "jpg", "image/webp" => "webp" }.freeze

    def self.validate(upload)
      return nil if upload.blank?
      return "El logo debe pesar menos de 5 MB." if upload.size > MAX_BYTES

      bytes = upload.read
      upload.rewind
      mime = Marcel::MimeType.for(StringIO.new(bytes))
      return "El logo debe ser PNG, JPG o WebP." unless MIME_TYPES.key?(mime) && upload.content_type == mime

      image = Vips::Image.new_from_buffer(bytes, "", access: :sequential)
      return "El logo debe medir entre 1 y 4096 píxeles por lado." unless
        image.width.between?(1, MAX_DIMENSION) && image.height.between?(1, MAX_DIMENSION)

      nil
    rescue Vips::Error, ArgumentError
      "No se pudo leer la imagen del logo."
    end

    def self.attach!(company, upload)
      old_blob = company.logo.blob if company.logo.attached?
      blob = ActiveStorage::Blob.create_and_upload!(
        key: "company-logos/#{company.id}/#{SecureRandom.uuid}",
        io: upload, filename: upload.original_filename,
        content_type: upload.content_type, identify: false
      )
      company.logo.attach(blob)
      old_blob&.purge_later
    rescue StandardError
      blob&.purge_later unless blob&.attachments&.exists?
      raise
    end
  end
end
