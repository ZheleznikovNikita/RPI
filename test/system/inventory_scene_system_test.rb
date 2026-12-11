require "application_system_test_case"

class InventorySceneSystemTest < ApplicationSystemTestCase
  setup do
    @game = create_game_session
    @game.inventory.add_item!(code: "potion", name: "Лечебное зелье", template: "potion", description: "Восстанавливает здоровье.")
    @game.inventory.add_item!(code: "key", name: "Ключ башни", template: "key", description: "Старая гравировка.")
    @game.update!(health: 65)
    visit login_path
    fill_in "Email", with: @game.user.email
    fill_in "Пароль", with: "Lantern!Orbit7Cedar"
    click_button "Войти"
    assert_current_path profile_path
  end

  test "inventory actions and backdrop are usable at desktop and mobile widths" do
    [ [ 1280, 900 ], [ 390, 844 ] ].each do |width, height|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
        width: width, height: height, deviceScaleFactor: 1, mobile: width < 600)
      visit game_path
      assert_equal width, page.evaluate_script("window.innerWidth")
      assert_selector "img[data-scene-background]"
      assert page.evaluate_async_script(<<~JS)
        const done = arguments[0];
        document.querySelector("[data-scene-background]").decode().then(() => done(true), () => done(false));
      JS
      find("[data-open-inventory]").click
      assert_selector "turbo-frame#inventory_contents[complete]"
      find("summary", text: "Ключ башни").click
      assert_text "Старая гравировка."
      assert page.evaluate_script(<<~JS)
        (() => {
          const dialog = document.querySelector("dialog[open]");
          const bounds = dialog.getBoundingClientRect();
          return bounds.left >= 0 && bounds.right <= innerWidth && dialog.scrollWidth <= dialog.clientWidth + 1;
        })()
      JS
      click_button "Применить к…"
      assert_field "Команда игрока", with: "Применить «Ключ башни» к "
      fill_in "Команда игрока", with: ""
    end

    find("[data-open-inventory]").click
    find("summary", text: "Лечебное зелье").click
    click_button "Использовать"
    assert_text "Предмет использован."
    assert_no_text "Лечебное зелье"
    assert_equal 90, @game.reload.health
    find("summary", text: "Ключ башни").click
    find("summary", text: "Выбросить…").click
    assert_text "Выбросить одну единицу?"
    click_button "Подтвердить"
    assert_text "Предмет выброшен."
    assert_no_text "Ключ башни"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "narrated change without scene tags replaces the picture and reload preserves it" do
    previous = Rails.configuration.x.narration_provider
    @game.update!(scene_context: { "location" => "tower", "time" => "night" })
    result = { possible: true, requires_exertion: false, narration: "Вы спустились в ледяную пещеру.",
      summary: "Игрок спустился с башни в пещеру.", health_delta: 0, stamina_delta: 0 }
    body = JSON.generate(choices: [ { finish_reason: "stop", message: { content: JSON.generate(result) } } ])
    response = Struct.new(:code, :body).new("200", body)
    provider = Storytelling::DeepseekProvider.new(api_key: "test", transport: ->(_) { response })
    Rails.configuration.x.narration_provider = provider
    visit game_path
    assert_selector "img[data-scene-background][src*='tower-night']"
    assert_selector "turbo-cable-stream-source[connected]", visible: :all
    fill_in "Команда игрока", with: "Спуститься в пещеру"
    click_button "Отправить"
    assert_text "Рассказчик готовит ответ"
    perform_enqueued_jobs
    assert_selector "img[data-scene-background][src*='tunnel']"
    refresh
    assert_selector "img[data-scene-background][src*='tunnel']"
  ensure
    Rails.configuration.x.narration_provider = previous
  end

  test "an open inventory refreshes when a completed story turn spends a carried item" do
    previous = Rails.configuration.x.narration_provider
    item = @game.inventory.add_item!(code: "horseshoe", name: "Подкова", template: "key")
    provider = Object.new
    provider.define_singleton_method(:name) { "test-spending" }
    provider.define_singleton_method(:model_identifier) { "test" }
    provider.define_singleton_method(:call) do |payload:|
      { "narration" => "Подкова улетела в кусты.", "summary" => "Герой выбросил подкову.",
        "item_spends" => [ { "item_id" => item.id, "quantity" => 1 } ] }
    end
    Rails.configuration.x.narration_provider = provider
    visit game_path
    assert_selector "turbo-cable-stream-source[connected]", visible: :all
    fill_in "Команда игрока", with: "Бросить подкову в кусты"
    click_button "Отправить"
    assert_text "Рассказчик готовит ответ"
    find("[data-open-inventory]").click
    within("#inventory-dialog") { assert_text "Подкова" }

    perform_enqueued_jobs
    within("#inventory-dialog") { assert_no_text "Подкова" }
    assert_not InventoryItem.exists?(item.id)
  ensure
    Rails.configuration.x.narration_provider = previous
  end
end
