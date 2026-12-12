class PlatformProspectScoring
  CRITERIA = {
    fleet_type: [ "Flota propia", 20, ->(p) { p.fleet_type == "own" } ],
    vehicle_count: [ "3 a 10 vehículos", 20, ->(p) { p.vehicle_count.between?(3, 10) } ],
    daily_deliveries: [ "30 a 150 entregas diarias", 20, ->(p) { p.daily_deliveries.between?(30, 150) } ],
    recurring_deliveries: [ "Entregas recurrentes", 10, ->(p) { p.recurring_deliveries } ],
    uses_excel: [ "Usa Excel", 10, ->(p) { p.uses_excel } ],
    uses_whatsapp: [ "Coordina por WhatsApp", 5, ->(p) { p.uses_whatsapp } ],
    admin_count: [ "Uno o dos administrativos", 5, ->(p) { p.admin_count.between?(1, 2) } ],
    province: [ "AMBA y alrededores", 10, ->(p) { geographic_fit?(p) } ]
  }.freeze

  def self.geographic_fit?(prospect)
    return false unless [ "Buenos Aires", "Ciudad Autónoma de Buenos Aires", "CABA" ].include?(prospect.province)
    prospect.province != "Buenos Aires" || prospect.locality.to_s.match?(/\A(?:adrog[ué]|avellaneda|banfield|berazategui|burzaco|ciudad evita|florencio varela|lan[uú]s|lomas de zamora|mor[oó]n|quilmes|san isidro|san mart[ií]n|tigre|vicente l[oó]pez|temperley|ituzaing[oó]|merlo|la plata|pilar|escobar|ezeiza|esteban echeverr[ií]a)\z/i)
  end

  def initialize(prospect)
    @prospect = prospect
  end

  def details
    CRITERIA.map do |field, (label, points, rule)|
      value = @prospect.public_send(field)
      known = (value.present? || value == false) && (field != :province || @prospect.locality.present? || @prospect.province.in?([ "CABA", "Ciudad Autónoma de Buenos Aires" ]))
      { label: label, known: known, points: known && rule.call(@prospect) ? points : 0 }
    end
  end

  def score = details.sum { |item| item[:points] }
  def known_criteria = details.count { |item| item[:known] }
  def pending = details.reject { |item| item[:known] }.map { |item| item[:label] }
  def grade
    return "Información insuficiente" if known_criteria < 4
    return "A" if score >= 80
    return "B" if score >= 60
    return "C" if score >= 40
    "D"
  end
end
