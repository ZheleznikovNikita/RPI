class InventoryItem < ApplicationRecord
  belongs_to :inventory

  scope :carried, -> { where(reserved: false) }
  scope :in_reserve, -> { where(reserved: true) }

  validates :template, inclusion: { in: ItemCatalog::TEMPLATES.keys }
  validates :icon_material, inclusion: { in: ItemCatalog::MATERIALS }

  def definition = ItemCatalog::TEMPLATES.fetch(template)

  normalizes :code, with: ->(value) { value.strip.downcase }
  validates :code, presence: true, length: { maximum: 80 },
    format: { with: /\A[a-z0-9][a-z0-9_-]*\z/ }, uniqueness: { scope: :inventory_id }
  validates :name, presence: true, length: { maximum: 120 }
  validates :description, length: { maximum: 2_000 }
  validates :quantity, numericality: { only_integer: true, in: 1..1_000_000 }
end
