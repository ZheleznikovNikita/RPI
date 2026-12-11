class Inventory < ApplicationRecord
  CAPACITY = 9

  belongs_to :game_session
  has_many :inventory_items, dependent: :destroy

  validates :game_session_id, uniqueness: true

  def add_item!(code:, name:, quantity: 1, description: "", template: "misc", icon_material: "plain")
    validate_quantity!(quantity)
    game_session.with_lock do
      game_session.ensure_active!
      item = inventory_items.find_or_initialize_by(code: code.to_s.strip.downcase)
      if item.new_record?
        item.assign_attributes(name: name, description: description, quantity: 0, template: template,
          icon_material: icon_material, reserved: inventory_items.carried.count >= CAPACITY)
      end
      item.quantity += quantity
      item.save!
      item
    end
  end

  # Called inside the same transaction that accepts the story turn.
  def award!(value)
    ItemCatalog.grants(value).each do |grant|
      template = grant.fetch("template")
      code = if ItemCatalog::TEMPLATES.fetch(template).amount.positive?
        fingerprint = Digest::SHA256.hexdigest(grant.fetch("name").unicode_normalize.downcase)
        "ai-#{template}-#{fingerprint}"
      else
        "ai-#{template}-#{SecureRandom.hex(16)}"
      end
      add_item!(code: code, name: grant.fetch("name"), description: grant.fetch("description"),
        quantity: grant.fetch("quantity"), template: template, icon_material: grant.dig("icon", "material"))
    end
  end

  def act!(item_id:, operation:)
    game_session.with_lock do
      game_session.ensure_active!
      reject_action!("Дождитесь ответа рассказчика.") if game_session.player_actions.pending.exists?
      item = inventory_items.find(item_id)
      case operation
      when "claim"
        reject_action!("Предмет уже в инвентаре.") unless item.reserved?
        reject_action!("Освободите слот в инвентаре.") if inventory_items.carried.count >= CAPACITY
        item.update!(reserved: false)
      when "use", "discard"
        reject_action!("Сначала заберите предмет из резерва.") if item.reserved?
        apply_effect!(item) if operation == "use"
        remove_item!(code: item.code)
      else
        reject_action!("Неизвестное действие.")
      end
      game_session.touch
    end
  end

  # The accepted turn already holds the playthrough lock and transaction.
  def spend!(value)
    Storytelling::InventorySpends.parse(value).each do |spend|
      item = inventory_items.carried.find(spend.fetch("item_id"))
      remove_item!(code: item.code, quantity: spend.fetch("quantity"))
    end
  end

  def remove_item!(code:, quantity: 1)
    validate_quantity!(quantity)
    game_session.with_lock do
      game_session.ensure_active!
      item = inventory_items.find_by!(code: code.to_s.strip.downcase)
      if item.quantity < quantity
        item.errors.add(:quantity, "недостаточно предметов")
        raise ActiveRecord::RecordInvalid, item
      end

      if item.quantity == quantity
        item.destroy!
      else
        item.update!(quantity: item.quantity - quantity)
      end
      item
    end
  end

  private

  def apply_effect!(item)
    definition = item.definition
    attribute = { "heal" => :health, "restore_stamina" => :stamina }[definition.effect]
    reject_action!("Этот предмет применяется через команду рассказчику.") unless attribute
    current = game_session.public_send(attribute)
    reject_action!("Показатель уже полностью восстановлен.") if current == 100
    game_session.update!(attribute => [ current + definition.amount, 100 ].min)
  end

  def reject_action!(message)
    errors.add(:base, message)
    raise ActiveRecord::RecordInvalid, self
  end

  def validate_quantity!(quantity)
    raise ArgumentError, "Количество должно быть положительным целым числом" unless quantity.is_a?(Integer) && quantity.positive?
  end
end
