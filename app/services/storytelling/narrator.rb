module Storytelling
  class Narrator
    ERROR_MESSAGE = "Не удалось получить продолжение истории. Попробуйте отправить действие ещё раз.".freeze
    Result = Data.define(:status, :text)

    def initialize(provider: Rails.configuration.x.narration_provider || OfflineProvider.new)
      @provider = provider
    end

    def call(command:, game_session: nil)
      return Result.new(status: "completed", text: OfflineProvider::MESSAGE) unless game_session

      _action, request = prepare_request(game_session, command)
      perform_request(request)
    end

    def enqueue(command:, game_session:)
      action, request = prepare_request(game_session, command)
      begin
        raise "Job enqueue failed" unless NarrationJob.perform_later(request.id)
      rescue StandardError
        reject_attempt(action, request, ERROR_MESSAGE)
        raise
      ensure
        LiveUpdates.broadcast(game_session.user)
      end
      request
    end

    def perform_request(request)
      action = request.player_action
      request.with_lock do
        return unless request.pending?
        request.start!
      end
      LiveUpdates.broadcast(action.game_session.user)
      begin
        # The adapter performs its network call here, outside database locks.
        response = @provider.call(payload: request.request_payload)
        validate_response!(response)
        request.succeed!(response: response)
        turn = action.complete!(request: request, summary: response.fetch("summary"))
        action.game_session.touch
        Result.new(status: "completed", text: turn.narration)
      rescue StandardError => error
        code = error.is_a?(DeepseekProvider::Error) ? error.diagnostic_code : error.class.name
        Rails.logger.error("Narration failed (#{code})")
        reject_attempt(action, request, "#{ERROR_MESSAGE} [#{code}]")
        Result.new(status: "error", text: ERROR_MESSAGE)
      ensure
        LiveUpdates.broadcast(action.game_session.user)
      end
    end

    private

    def prepare_request(game, command)
      game.with_lock do
        action = game.submit_action!(command: command)
        history = game.player_actions.completed.reorder(position: :desc).limit(10).to_a.reverse.map do |previous|
          { "command" => previous.command, "narration" => previous.story_turn&.narration }
        end
        request = action.request_ai!(purpose: "narration", provider: @provider.name, model_identifier: @provider.model_identifier,
          payload: { "command" => command, "summary" => game.summary, "history" => history,
            "scene" => game.opening_scene, "scene_title" => game.title,
            "scene_context" => game.current_scene,
            "inventory" => game.inventory.inventory_items.carried.order(:id).limit(Inventory::CAPACITY).map do |item|
              { "id" => item.id, "name" => item.name, "description" => item.description, "template" => item.template,
                "quantity" => item.quantity }
            end,
            "music_mood" => game.current_music_mood,
            "player_stats" => { "health" => game.health, "stamina" => game.stamina } })
        game.touch
        [ action, request ]
      end
    end

    def validate_response!(response)
      unless response.is_a?(Hash) && %w[narration summary].all? { |key| response[key].is_a?(String) && response[key].present? && response[key].length <= 20_000 }
        raise ArgumentError, "Invalid narrator response"
      end
      StatChanges.parse(response)
    end

    def reject_attempt(action, request, message)
      request.reload.fail!(message: message) if request.reload.pending? || request.running?
      action.reload.cancel! if action.reload.pending?
      action.game_session.touch
    end
  end
end
