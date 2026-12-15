require "test_helper"

class IncidentsHelperTest < ActionView::TestCase
  test "WhatsApp links require an unambiguous international number and no message parameters" do
    assert_equal "541155501020", v4_whatsapp_digits("+54 11 5550-1020")
    assert_nil v4_whatsapp_digits("11 5550-1020")
    assert_nil v4_whatsapp_digits("+54 foo 11 5550-1020")
    assert_nil v4_whatsapp_digits("+54 11 5550-1020?text=hola")

    assert_includes v4_phone("+54 11 5550-1020"), 'href="https://wa.me/541155501020"'
    assert_no_match(/href|wa\.me/, v4_phone("11 5550-1020"))
  end
end
