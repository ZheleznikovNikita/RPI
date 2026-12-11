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

  test "narrated loss removes the horseshoe before the next request while inspection keeps it" do
    item = @inventory.add_item!(code: "horseshoe", name: "Подкова", template: "key")
    inventories = []
    provider = Storytelling::DeepseekProvider.new(api_key: "test", transport: lambda do |body|
      inventory = JSON.parse(body.fetch(:messages).last.fetch(:content)).fetch("inventory")
      inventories << inventory
      narration = case inventories.size
      when 1 then "Вы осматриваете подкову и кладёте её обратно в карман."
      when 2 then "Вы бросаете подкову в траву у реки. Разворачиваетесь и шагаете прочь."
      else "Действие невозможно. Подковы больше нет в рюкзаке."
      end
      result = { possible: inventories.size < 3, narration: narration, summary: "Герой у реки.",
        requires_exertion: false, health_delta: 0, stamina_delta: 0, item_spends: [] }
      envelope = JSON.generate(choices: [ { finish_reason: "stop", message: { content: JSON.generate(result) } } ])
      Struct.new(:code, :body).new("200", envelope)
    end)
    narrator = Storytelling::Narrator.new(provider: provider)
    narrator.call(command: "Осмотреть подкову", game_session: @game)
    assert InventoryItem.exists?(item.id)

    narrator.call(command: "Бросить подкову в траву", game_session: @game)
    assert_not InventoryItem.exists?(item.id)
    assert_equal [ { "item_id" => item.id, "quantity" => 1 } ], @game.ai_requests.last.response_payload["item_spends"]
    get game_inventory_path
    assert_no_match "Подкова", response.body

    result = narrator.call(command: "Снова бросить подкову", game_session: @game)
    assert_equal [ [ item.id ], [ item.id ], [] ], inventories.map { |inventory| inventory.pluck("id") }
    assert_match "Подковы больше нет", result.text
  end

  test "structured spending removes only the requested quantity and applies once on replay" do
    item = @inventory.add_item!(code: "stones", name: "Камень", quantity: 2)
    action = @game.submit_action!(command: "Бросить камень")
    request = successful_request(action, response: { "narration" => "Камень упал в воду.",
      "item_spends" => [ { "item_id" => item.id, "quantity" => 1 } ] })
    2.times { action.complete!(request: request, summary: "Камень утонул") }
    assert_equal 1, item.reload.quantity
  end

  test "discarding the blueprint and the silver key in the story removes both from the inventory" do
    @inventory.add_item!(code: "blueprint", name: "Чертёж", template: "document")
    @inventory.add_item!(code: "silver-key", name: "Серебряный ключ", template: "key")
    reply = { narration: "Вы швыряете чертёж и ключ на пол, разворачиваетесь и выбегаете наружу.",
      summary: "Герой выбежал наружу без вещей.", possible: true, requires_exertion: false, health_delta: 0, stamina_delta: 0 }
    body = JSON.generate(choices: [ { finish_reason: "stop", message: { content: JSON.generate(reply) } } ])
    provider = Storytelling::DeepseekProvider.new(api_key: "test", transport: ->(_) { Struct.new(:code, :body).new("200", body) })
    result = Storytelling::Narrator.new(provider: provider).call(command: "Брошу все свои вещи и убегу", game_session: @game)
    assert_equal "completed", result.status
    assert_empty @inventory.inventory_items.reload
    get game_inventory_path
    assert_select ".inventory-empty"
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
