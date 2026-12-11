class GameController < ApplicationController
  def show
    @game_session = current_user&.active_game_session
    if !@game_session && current_user && Storytelling::LiveUpdates.snapshot_game(current_user)&.completed?
      redirect_to statistics_path(from: "finished_game")
      return
    end
    @opening = @game_session ? { title: @game_session.title, intro: @game_session.opening_scene } : preview_opening
    @story_actions = @game_session ? @game_session.player_actions.completed.includes(:story_turns).to_a : []
    load_inventory(@game_session)
  end

  def new
    if user_signed_in?
      @game_session = current_user.active_game_session
    else
      redirect_to game_path
    end
  end

  def state
    unless current_user
      head :unauthorized
      return
    end
    game = Storytelling::LiveUpdates.snapshot_game(current_user)
    Storytelling::LiveUpdates.expire_stale!(game) if game&.active?
    response.headers["Cache-Control"] = "no-store"
    render turbo_stream: turbo_stream.update("live-state", partial: "game/live_state", locals: { game: game })
  end

  def inventory
    unless current_user
      head :unauthorized
      return
    end
    load_inventory(current_user.active_game_session)
    response.headers["Cache-Control"] = "no-store"
    render partial: "game/inventory_frame"
  end

  def inventory_action
    return head :unauthorized unless current_user

    game = current_user.game_sessions.active.find(params[:game_session_id])
    operation = params[:operation]
    return inventory_reply("Подтвердите выбрасывание.", :unprocessable_entity) if operation == "discard" && params[:confirmed] != "1"

    game.inventory.act!(item_id: params[:id], operation: operation)
    Storytelling::LiveUpdates.broadcast(current_user)
    message = { "use" => "Предмет использован.", "discard" => "Предмет выброшен.", "claim" => "Предмет добавлен в инвентарь." }.fetch(operation)
    inventory_reply(message, :ok)
  rescue ActiveRecord::RecordNotFound
    inventory_reply("Предмет или прохождение изменились.", :not_found)
  rescue ActiveRecord::RecordInvalid => error
    inventory_reply(error.record.errors.full_messages.to_sentence, :unprocessable_entity)
  rescue ActiveRecord::StatementTimeout
    inventory_reply("Инвентарь обновляется. Попробуйте ещё раз.", :conflict)
  end

  def start
    unless user_signed_in?
      redirect_to game_path
      return
    end

    current_user.with_lock do
      active = current_user.reload.active_game_session
      if active && params[:replace_game_session_id].to_s != active.id.to_s
        redirect_to new_game_path, alert: "Подтвердите замену текущего прохождения."
        return
      end
      current_user.start_game_session!(opening: preview_opening)
      session.delete(:opening_scene_index)
    end

    Storytelling::LiveUpdates.broadcast(current_user)
    redirect_to game_path, status: :see_other
  rescue ActiveRecord::StatementTimeout, ActiveRecord::RecordNotUnique
    redirect_to root_path, alert: "Прохождение сейчас обновляется. Попробуйте ещё раз."
  end

  def finish
    game = current_user&.active_game_session
    unless game
      redirect_to game_path, alert: "Нет активного прохождения для завершения."
      return
    end

    if params[:game_session_id].present? && params[:game_session_id].to_s != game.id.to_s
      redirect_to game_path, alert: "Прохождение изменилось. Обновите страницу перед завершением."
      return
    end

    game.finish!
    Storytelling::LiveUpdates.broadcast(current_user)
    redirect_to statistics_path(from: "finished_game"), notice: "Прохождение завершено. Результат сохранён.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound, ActiveRecord::StatementTimeout
    redirect_to game_path, alert: "Сначала дождитесь завершения текущего действия."
  end

  def command
    command = params[:command]
    unless command.is_a?(String) && command.strip.present? && command.length <= 2_000
      respond_to_command(status: "invalid", text: "Введите действие длиной от 1 до 2000 символов.", http_status: :unprocessable_entity)
      return
    end

    game = current_user&.active_game_session
    if params[:game_session_id].present? && params[:game_session_id].to_s != game&.id.to_s
      respond_to_command(status: "conflict", text: "Прохождение изменилось. Обновите страницу перед отправкой.", http_status: :conflict)
      return
    end

    if current_user && !game
      if Storytelling::LiveUpdates.snapshot_game(current_user)&.completed?
        respond_to_command(status: "conflict", text: "Прохождение завершено. Начните новую игру из главного меню.", http_status: :conflict)
        return
      end
      current_user.with_lock do
        game = current_user.reload.active_game_session || current_user.start_game_session!(opening: preview_opening)
        session.delete(:opening_scene_index)
      end
    end

    if game && request.headers["X-RPI-Live"] == "1" && request.format.json?
      begin
        pending = Storytelling::Narrator.new.enqueue(command: command.strip, game_session: game)
      rescue ActiveRecord::ActiveRecordError
        raise
      rescue StandardError
        respond_to_command(status: "error", text: Storytelling::Narrator::ERROR_MESSAGE, http_status: :service_unavailable, game: game)
        return
      end
      render json: { status: "accepted", text: "Рассказчик готовит ответ…", game_session_id: game.id, request_id: pending.id }, status: :accepted
      return
    end
    result = Storytelling::Narrator.new.call(command: command.strip, game_session: game)
    respond_to_command(status: result.status, text: result.text, http_status: result.status == "error" ? :bad_gateway : :ok, game: game)
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::RecordNotFound, ActiveRecord::StatementTimeout
    respond_to_command(status: "conflict", text: "Действие ещё обрабатывается или прохождение изменилось. Обновите страницу и попробуйте снова.", http_status: :conflict)
  end

  private

  def load_inventory(game)
    @inventory_game = game
    items = game ? game.inventory.inventory_items.order(:name, :id).to_a : []
    @reserve_items, @inventory_items = items.partition(&:reserved?)
  end

  def inventory_reply(message, status)
    respond_to do |format|
      format.json { render json: { message: message }, status: status }
      format.html { redirect_to game_path, notice: message, status: :see_other }
    end
  end

  def preview_opening
    index = session[:opening_scene_index]
    unless index.is_a?(Integer) && index.between?(0, StartingScenes::SCENES.length - 1)
      index = Random.rand(StartingScenes::SCENES.length)
      session[:opening_scene_index] = index
    end
    StartingScenes::SCENES.fetch(index)
  end

  def respond_to_command(status:, text:, http_status:, game: nil)
    respond_to do |format|
      format.json { render json: { status: status, text: text, game_session_id: game&.id }, status: http_status }
      format.html do
        flash[:story_feedback] = text unless status == "completed" && game
        flash[:story_feedback_status] = status
        flash[:animate_story] = status == "completed"
        redirect_to game_path, status: :see_other
      end
    end
  end
end
