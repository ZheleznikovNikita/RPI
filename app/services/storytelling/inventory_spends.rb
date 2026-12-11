module Storytelling
  module InventorySpends
    LOSS = /(?:\A|[.!?]\s+)вы\s+(?:бросаете|швыряете|кидаете|выбрасываете|оставляете)\s+([^.!?;]+?)(?=\s+(?:в|во|на|под|за|у|около|возле|к|из)\s|[,.;!?]|\z)/i
    RECOVERY = /\b(?:подбираете|поднимаете|возвращаете|забираете|ловите|поймали|подобрали|возвращается|удерживаете|остаётся у вас)\b/i
    ALL_ITEMS = /\A(?:все (?:свои )?(?:вещи|предметы)|вс[её] содержимое рюкзака)\z/

    def self.parse(value)
      return [] if value.nil?
      raise ArgumentError, "Invalid inventory spends" unless value.is_a?(Array) && value.size <= Inventory::CAPACITY

      ids = []
      value.map do |entry|
        raise ArgumentError, "Invalid inventory spend" unless entry.is_a?(Hash)

        id = entry["item_id"]
        amount = entry["quantity"]
        unless id.is_a?(Integer) && id.positive? && amount.is_a?(Integer) && amount.positive? && !ids.include?(id)
          raise ArgumentError, "Invalid inventory spend"
        end
        ids << id
        { "item_id" => id, "quantity" => amount }
      end
    end

    def self.from_reply(value, narration:, inventory:)
      spends = parse(value)
      carried = Array(inventory).select { |item| item.is_a?(Hash) && item["id"].is_a?(Integer) }
      carried_by_id = carried.index_by { |item| item["id"] }
      spends.each do |spend|
        item = carried_by_id[spend["item_id"]]
        unless item && spend["quantity"] <= item["quantity"].to_i
          raise ArgumentError, "Inventory spend exceeds request inventory"
        end
      end
      return spends if RECOVERY.match?(narration)

      object = narration.match(LOSS)&.[](1)
      return spends unless object

      inferred = infer_named_losses(object, carried)
      inferred_by_id = inferred.index_by { |spend| spend.fetch("item_id") }
      inferred_by_id.merge(spends.index_by { |spend| spend.fetch("item_id") }).values
    end

    def self.infer_named_losses(object, carried)
      object = object.downcase.squish
      if ALL_ITEMS.match?(object)
        return carried.map { |item| { "item_id" => item.fetch("id"), "quantity" => item.fetch("quantity") } }
      end

      # Each name must resolve to one carried record. A short name such as "ключ"
      # may match "Серебряный ключ", but only if no other key also matches.
      items = object.split(/\s+и\s+/).map { |name| resolve_item(name.delete_prefix("«").delete_suffix("»"), carried) }
      return [] if items.any?(&:nil?) || items.uniq.size != items.size

      items.map { |item| { "item_id" => item.fetch("id"), "quantity" => 1 } }
    end
    private_class_method :infer_named_losses

    def self.resolve_item(name, carried)
      matches = carried.select do |item|
        name_forms(item["name"]).include?(name) ||
          (!name.include?(" ") && name_forms(item["name"].to_s.split.last).include?(name))
      end
      matches.first if matches.one?
    end
    private_class_method :resolve_item

    def self.name_forms(name)
      base = name.to_s.downcase.squish
      [ base, base.sub(/а\z/, "у"), base.sub(/я\z/, "ю") ]
    end
    private_class_method :name_forms
  end
end
