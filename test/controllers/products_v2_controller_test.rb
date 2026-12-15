require "test_helper"

class ProductsV2ControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "directory and native product dialog use the approved fields and tenant data" do
    get products_path
    assert_response :success
    assert_select "#head h1", text: "Productos"
    assert_select "#directory .dirBox .dirRow"
    assert_select "#directory .dirIdentity strong", text: products(:bread).name
    assert_select "#directory .dirIdentity strong", text: products(:almonds).name, count: 0
    get products_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_equal "text/html", response.media_type
    get new_product_path
    assert_response :success
    assert_select "dialog#modal[data-v2-auto-open] form#productForm"
    assert_select "#productName[name='product[name]']"
    assert_select "#productForm select", count: 0
  end

  test "product name can be created and edited without presenting a unit in the dialog" do
    assert_difference "Product.count", 1 do
      post products_path, params: { product: { name: "Agua retornable" } }
    end
    product = Product.order(:id).last
    assert_redirected_to products_path
    assert_equal "unit", product.unit
    get edit_product_path(product)
    assert_response :success
    assert_select "#productForm input[value='Agua retornable']"
    patch product_path(product), params: { product: { name: "Agua mineral" } }
    assert_redirected_to products_path
    assert_equal "Agua mineral", product.reload.name
  end

  test "invalid product keeps the dialog open and other companies cannot edit" do
    post products_path, params: { product: { name: "" } }
    assert_response :unprocessable_entity
    assert_select "dialog#modal[data-v2-auto-open] .bad[role=alert]"
    get edit_product_path(products(:almonds))
    assert_response :not_found
  end

  test "a catalog product accepts the unit chosen on an individual delivery" do
    product = companies(:one).products.create!(name: "Fruta surtida", unit: "unit")
    order = companies(:one).delivery_orders.create!(customer: customers(:one),
      scheduled_date: companies(:one).local_date, operation_kind: "delivery", package_count: 2,
      delivery_order_items_attributes: [ { product: product, description: product.name, unit: "box", quantity: 2 } ])
    assert_equal product.id, order.delivery_order_items.sole.product_id
    assert_equal "box", order.delivery_order_items.sole.unit
    assert_equal "unit", product.reload.unit
  end
end
