class BrandLogosController < ApplicationController
  def show
    company = Company.find_by(id: params[:company_id])
    return head :not_found unless company && (current_user.super_admin? || current_company&.id == company.id)
    return head :not_found unless company.logo.attached? &&
      ActiveSupport::SecurityUtils.secure_compare(company.logo.blob.key, params[:v].to_s)

    dimensions = { header: 96, favicon: 32, apple: 180, icon_192: 192, icon_512: 512, maskable_192: 192, maskable_512: 512 }
    size = params[:size].to_s
    return head :not_found unless dimensions.key?(size.to_sym)

    pixels = dimensions.fetch(size.to_sym)
    inset = size.start_with?("maskable") ? (pixels * 0.7).round : pixels
    variant = company.logo.variant(resize_to_limit: [ inset, inset ],
      saver: { strip: true }, format: :png).processed
    image = Vips::Image.new_from_buffer(variant.image.download, "")
    canvas = Vips::Image.black(pixels, pixels).new_from_image([ 255, 255, 255, 0 ])
    image = image.colourspace("srgb") if image.interpretation != :srgb
    image = image.bandjoin(255) if image.bands == 3
    output = canvas.insert(image, (pixels - image.width) / 2, (pixels - image.height) / 2).pngsave_buffer
    response.headers["Cache-Control"] = "private, no-store"
    send_data output, type: "image/png", disposition: :inline
  end
end
