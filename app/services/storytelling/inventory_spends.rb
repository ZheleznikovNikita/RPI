module Storytelling
  module InventorySpends
    LOSS = /(?:\A|[.!?]\s+)вы\s+(?:бросаете|швыряете|кидаете|выбрасываете|оставляете)\s+([^.!?;,]+)/i
    RECOVERY = /\b(?:подбираете|поднимаете|возвращаете|забираете|ловите|поймали|подобрали|возвращается|удерживаете|остаётся у вас)\b/i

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
      return spends if spends.present? || RECOVERY.match?(narration)

      # Some responses omit structured changes. Infer only unambiguous single-item loss.
      object = narration.match(LOSS)&.[](1)
      return [] unless object

      matches = carried.select do |item|
        name = item["name"].to_s.downcase
        next false if name.blank?

        forms = [ name, name.sub(/а\z/, "у"), name.sub(/я\z/, "ю") ].uniq
        object.downcase.match?(/\A(?:«)?#{Regexp.union(forms)}(?:»)?(?:\z|\s+(?:в|во|на|под|за|у|около|возле|к|из)\s)/)
      end
      return [] unless matches.one?

      [ { "item_id" => matches.first.fetch("id"), "quantity" => 1 } ]
    end
  end
end
