require "vips"
require "stringio"
require "digest"

class IncidentPhotoUpload
  MAX_SOURCE_BYTES = 10.megabytes
  MAX_STORED_BYTES = 2.megabytes
  MAX_PIXELS = 16_000_000

  def self.prepare(upload)
    raise ArgumentError, "Adjuntá una fotografía válida" unless upload.respond_to?(:read) && upload.respond_to?(:size)
    raise ArgumentError, "La fotografía supera 10 MB" unless upload.size.between?(1, MAX_SOURCE_BYTES)
    upload.rewind if upload.respond_to?(:rewind)
    source = upload.read(MAX_SOURCE_BYTES + 1)
    raise ArgumentError, "La fotografía supera 10 MB" if source.bytesize > MAX_SOURCE_BYTES
    mime = Marcel::MimeType.for(StringIO.new(source))
    raise ArgumentError, "Usá una fotografía JPEG, PNG o WebP" unless mime.in?(%w[image/jpeg image/png image/webp])
    image = Vips::Image.new_from_buffer(source, "", access: :sequential, fail_on: :error)
    raise ArgumentError, "La fotografía tiene demasiados píxeles" if image.width * image.height > MAX_PIXELS
    image = image.autorot
    image = image.thumbnail_image(1600, height: 1600, size: :down) if image.width > 1600 || image.height > 1600
    bytes = image.write_to_buffer(".jpg", strip: true)
    raise ArgumentError, "La fotografía supera 2 MB después de procesarla" unless bytes.bytesize.between?(1, MAX_STORED_BYTES)
    { bytes: bytes, sha256: Digest::SHA256.hexdigest(source), width: image.width, height: image.height }
  rescue Vips::Error
    raise ArgumentError, "No se pudo leer la fotografía"
  end
end
