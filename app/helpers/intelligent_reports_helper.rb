module IntelligentReportsHelper
  def analysis_path(options = {})
    admin_intelligent_reports_path({ kind: @kind, date: @start, section: @section }.merge(options))
  end

  def analysis_money(value)
    return "No disponible" if value.nil?

    number_to_currency(value, unit: "$", precision: value.to_d.frac.zero? ? 0 : 2, separator: ",", delimiter: ".")
  end

  def analysis_detail(label, key, **options)
    link_to label, analysis_path({ detail: key }.merge(options.delete(:params) || {})),
      { class: "analysis-link", data: { turbo_frame: "drawer" } }.merge(options)
  end

  def analysis_change(value, baseline)
    return "Sin base comparable" if value.nil? || baseline.nil? || baseline.to_d.zero?

    change = (value.to_d - baseline.to_d) / baseline.to_d.abs * 100
    "#{'+' if change.positive?}#{number_with_precision(change, precision: 1, separator: ',')}% vs. período anterior"
  end

  def analysis_record_path(row)
    case row[:target]
    when "account" then history_admin_customer_path(row[:id])
    when "customer" then edit_admin_customer_path(row[:id])
    when "stop" then edit_admin_stop_path(row[:id])
    when "reconciliation" then reconciliation_admin_delivery_route_path(row[:id])
    when "operation" then admin_sync_operation_path(row[:id])
    when "opportunities" then admin_commercial_opportunities_path
    end
  end
end
