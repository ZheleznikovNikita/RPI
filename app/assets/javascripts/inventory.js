(function () {
  document.addEventListener("DOMContentLoaded", function () {
    var trigger = document.querySelector("[data-open-inventory]");
    var dialog = document.getElementById("inventory-dialog");
    if (!trigger || !dialog) return;
    var message = dialog.querySelector("[data-inventory-message]");
    var busy = false;

    function showMessage(text) {
      message.textContent = text;
      message.hidden = !text;
    }

    dialog.addEventListener("submit", async function (event) {
      var form = event.target;
      if (!form.matches("[data-inventory-action]")) return;
      event.preventDefault();
      if (busy) return;
      busy = true;
      if (event.submitter) event.submitter.disabled = true;
      try {
        var response = await fetch(form.action, {
          method: "POST",
          body: new FormData(form),
          headers: { Accept: "application/json" },
          signal: AbortSignal.timeout(10000)
        });
        if (response.status === 401) {
          showMessage("Войдите снова, чтобы изменить инвентарь.");
          return;
        }
        showMessage((await response.json()).message);
        if (response.ok) dialog.querySelector("turbo-frame[src]").reload();
      } catch (_) {
        showMessage("Не удалось обновить инвентарь. Откройте его снова, чтобы проверить состояние.");
      } finally {
        busy = false;
        if (event.submitter) event.submitter.disabled = false;
      }
    });

    dialog.addEventListener("click", function (event) {
      var apply = event.target.closest("[data-apply-item]");
      if (!apply) return;
      var input = document.getElementById("player-command");
      if (input.readOnly) return showMessage("Дождитесь ответа рассказчика.");
      if (input.value.trim()) return showMessage("Сначала отправьте или очистите текущую команду.");
      input.value = "Применить «" + apply.dataset.applyItem + "» к ";
      input.dispatchEvent(new Event("input", { bubbles: true }));
      dialog.close();
      input.focus();
    });

    trigger.addEventListener("click", function () {
      if (dialog.open) return;
      var menu = document.querySelector("[data-game-menu]");
      if (menu) menu.open = false;
      dialog.showModal();
      showMessage("");
      var frame = dialog.querySelector("turbo-frame[src]");
      if (frame && frame.complete && typeof frame.reload === "function") frame.reload();
      trigger.setAttribute("aria-expanded", "true");
    });

    dialog.querySelector("[data-close-inventory]").addEventListener("click", function () {
      dialog.close();
    });

    dialog.addEventListener("click", function (event) {
      if (event.target !== dialog) return;
      var bounds = dialog.getBoundingClientRect();
      if (event.clientX < bounds.left || event.clientX > bounds.right || event.clientY < bounds.top || event.clientY > bounds.bottom) {
        dialog.close();
      }
    });

    dialog.addEventListener("close", function () {
      trigger.setAttribute("aria-expanded", "false");
    });
  });
})();
