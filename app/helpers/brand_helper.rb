module BrandHelper
  def brand_identity
    @brand_identity ||= BrandIdentity.new(current_user.respond_to?(:super_admin?) && current_user.super_admin? ? nil : current_company)
  end

  def brand_title(section = nil)
    brand_identity.title(section)
  end
end
