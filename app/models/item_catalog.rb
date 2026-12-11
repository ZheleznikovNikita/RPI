module ItemCatalog
  Template = Data.define(:effect, :amount, :icon)
  TEMPLATES = {
    "potion" => Template.new("heal", 25, "flask"),
    "ration" => Template.new("restore_stamina", 20, "ration"),
    "key" => Template.new("contextual", 0, "key"),
    "tool" => Template.new("contextual", 0, "tool"),
    "document" => Template.new("contextual", 0, "book"),
    "misc" => Template.new("none", 0, "pack")
  }.freeze
  MATERIALS = %w[plain silver gold wood].freeze

  def self.grants(value)
    return [] unless value.is_a?(Array)

    value.first(3).filter_map { |raw| normalize(raw) }
  end

  def self.normalize(raw)
    return unless raw.is_a?(Hash)

    template = raw["template"]
    definition = TEMPLATES[template]
    return unless definition && raw["effect"] == definition.effect

    name = raw["name"]
    description = raw["description"]
    quantity = raw["quantity"]
    return unless name.is_a?(String) && name.strip.present? && name.length <= 120
    return unless description.is_a?(String) && description.length <= 600
    return unless quantity.is_a?(Integer) && quantity.between?(1, definition.amount.positive? ? 20 : 1)

    icon = raw["icon"].is_a?(Hash) ? raw["icon"] : {}
    material = MATERIALS.include?(icon["material"]) ? icon["material"] : "plain"
    { "template" => template, "effect" => definition.effect, "name" => name.squish,
      "description" => description.strip, "quantity" => quantity,
      "icon" => { "base" => definition.icon, "material" => material } }
  end
end
