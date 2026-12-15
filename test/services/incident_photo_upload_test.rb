require "test_helper"
require "vips"

class IncidentPhotoUploadTest < ActiveSupport::TestCase
  test "accepts image bytes, converts privately to JPEG, and rejects disguised files" do
    png = Vips::Image.black(2, 2).write_to_buffer(".png")
    prepared = IncidentPhotoUpload.prepare(StringIO.new(png))
    assert_equal Digest::SHA256.hexdigest(png), prepared.fetch(:sha256)
    assert_equal [ 2, 2 ], prepared.values_at(:width, :height)
    assert_equal "\xFF\xD8".b, prepared.fetch(:bytes).byteslice(0, 2)
    assert_raises(ArgumentError) { IncidentPhotoUpload.prepare(StringIO.new("<svg></svg>")) }
  end
end
