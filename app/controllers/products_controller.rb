class ProductsController < ManagementController
  layout "admin_v2"
  before_action { @v2_page = :products }
  before_action :set_product, only: [ :show, :edit, :update ]
  before_action :load_products, only: [ :index, :new, :create, :edit, :update ]

  def index
    render :index, formats: :html if request.format.turbo_stream?
  end

  def new
    @product = Current.company.products.new
  end

  def create
    @product = Current.company.products.new(product_params)
    @product.unit ||= "unit"
    if @product.save
      redirect_to products_path, notice: "Producto creado correctamente.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
    redirect_to edit_product_path(@product), status: :see_other
  end

  def edit
  end

  def update
    if @product.update(product_params)
      redirect_to products_path, notice: "Producto actualizado correctamente.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_product
    @product = Current.company.products.find(params[:id])
  end

  def product_params
    params.expect(product: [ :sku, :name, :unit, :package_content_quantity, :package_content_unit, :active ])
  end

  def load_products
    @products = Current.company.products.alphabetical.to_a
  end
end
