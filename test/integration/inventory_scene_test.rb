require "test_helper"

class InventorySceneTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @game = create_game_session
    @inventory = @game.inventory
    post login_path, params: { email: @game.user.email, password: "Lantern!Orbit7Cedar" }
  end

  def potion
    { "template" => "potion", "effect" => "heal", "name" => "Зелье", "description" => "Лечебный настой",
      "quantity" => 2, "icon" => { "base" => "<svg onload='alert(1)'>", "material" => "silver" } }
  end

  test "atomic turn awards validated items once and persists scene across requests" do
    action = @game.submit_action!(command: "Забрать зелье и войти в лес")
    request = action.request_ai!(purpose: "narration", provider: "test", model_identifier: "test", payload: { "command" => action.command })
    request.start!
    request.succeed!(response: { "narration" => "Вы нашли зелья в лесу.", "summary" => "Лес",
      "item_grants" => [ potion, potion.merge("effect" => "execute") ],
      "scene" => { "location" => "forest", "time" => "night", "url" => "https://invalid.example" } })
    2.times { action.complete!(request: request, summary: "Лес") }

    item = @inventory.inventory_items.sole
    assert_equal 2, item.quantity
    assert_equal "flask", item.definition.icon
    assert_equal "silver", item.icon_material
    assert_equal({ "location" => "forest", "time" => "night" }, @game.reload.current_scene)
    assert_equal 1, @game.story_turns.count

    get game_path
    assert_select "img[data-scene-background][src*='forest-night']"
    assert_not_includes response.body, "invalid.example"
    assert_not_includes response.body, "onload="
    get game_state_path
    assert_select "[data-scene-update*='forest-night']"
  end

  test "full inventory stacks existing supplies and preserves overflow until claimed" do
    @inventory.award!([ potion ])
    8.times { |index| @inventory.add_item!(code: "item-#{index}", name: "Предмет #{index}") }
    @inventory.award!([ potion, potion.merge("name" => "Другой настой") ])
    assert_equal 4, @inventory.inventory_items.carried.find_by!(name: "Зелье").quantity
    saved = @inventory.inventory_items.in_reserve.sole
    assert_equal 2, saved.quantity
    act_on(saved, "claim")
    assert_response :unprocessable_entity
    @inventory.remove_item!(code: "item-0")
    act_on(saved, "claim")
    assert_response :ok
    assert_not saved.reload.reserved?
    assert_equal 9, @inventory.inventory_items.carried.count
  end

  test "local use restores health without a narrator and discard needs confirmation" do
    @game.update!(health: 85)
    @inventory.award!([ potion ])
    item = @inventory.inventory_items.sole
    assert_no_difference "AiRequest.count" do
      act_on(item, "use")
      assert_response :ok
    end
    assert_equal 100, @game.reload.health
    assert_equal 1, item.reload.quantity
    act_on(item, "use")
    assert_response :unprocessable_entity
    act_on(item, "discard")
    assert_response :unprocessable_entity
    assert_equal 1, item.reload.quantity
    act_on(item, "discard", confirmed: "1")
    assert_response :ok
    assert_not InventoryItem.exists?(item.id)
  end

  test "inventory mutations reject another player's item and a pending turn" do
    foreign = create_game_session.inventory.add_item!(code: "secret", name: "Чужой")
    act_on(foreign, "discard", confirmed: "1")
    assert_response :not_found
    own = @inventory.add_item!(code: "own", name: "Свой")
    @game.submit_action!(command: "Ждать")
    act_on(own, "discard", confirmed: "1")
    assert_response :unprocessable_entity
    assert InventoryItem.exists?(own.id)
  end

  test "catalog uses location then time and weather and has a local fallback" do
    assert_equal "scenes/gate-dusk.webp", SceneBackgrounds.select({ "location" => "gate", "weather" => "fog" }).file
    assert_equal "scenes/gate.webp", SceneBackgrounds.select({ "location" => "other", "time" => "night" }).file
    assert_operator SceneBackgrounds::CATALOG.size, :>, 6
    SceneBackgrounds::CATALOG.each { |entry| assert Rails.root.join("app/assets/images", entry.file).file? }
  end

  private

  def act_on(item, operation, **extra)
    post game_inventory_item_path(item, format: :json), params: { game_session_id: @game.id, operation: operation, **extra }
  end
end
