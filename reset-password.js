// uniVERSE — set new password
// This page is only reachable via the link Supabase emails from
// resetPasswordForEmail(). Supabase's client library automatically
// reads the recovery token out of the URL and starts a temporary
// session, which is what lets updateUser() below work.

(function () {
  const resetCard = document.getElementById("reset-card");
  const doneCard = document.getElementById("done-card");
  const invalidCard = document.getElementById("invalid-card");
  const form = document.getElementById("new-password-form");

  const newPassword = document.getElementById("new-password");
  const confirmNewPassword = document.getElementById("confirm-new-password");
  const confirmHint = document.getElementById("confirm-new-password-hint");

  function setError(input, errorEl, message) {
    if (message) {
      input.classList.add("is-invalid");
      errorEl.textContent = message;
    } else {
      input.classList.remove("is-invalid");
      errorEl.textContent = "";
    }
  }

  function validatePassword() {
    const el = document.getElementById("new-password-error");
    const val = newPassword.value;
    if (!val) return (setError(newPassword, el, "Enter a new password"), false);
    if (val.length < 8) return (setError(newPassword, el, "Use at least 8 characters"), false);
    setError(newPassword, el, "");
    return true;
  }

  function checkMatch() {
    if (!confirmNewPassword.value) {
      confirmHint.textContent = "";
      confirmNewPassword.classList.remove("is-invalid");
      return false;
    }
    const matches = confirmNewPassword.value === newPassword.value;
    confirmHint.textContent = matches ? "Passwords match" : "Passwords don't match yet";
    confirmHint.classList.toggle("is-match", matches);
    confirmNewPassword.classList.toggle("is-invalid", !matches);
    return matches;
  }

  newPassword.addEventListener("blur", validatePassword);
  confirmNewPassword.addEventListener("input", checkMatch);

  form.addEventListener("submit", async function (e) {
    e.preventDefault();

    const checks = [validatePassword(), checkMatch()];
    if (!checks.every(Boolean)) return;

    const submitBtn = form.querySelector('button[type="submit"]');
    submitBtn.disabled = true;
    submitBtn.textContent = "Updating...";

    const { error } = await supabaseClient.auth.updateUser({
      password: newPassword.value,
    });

    submitBtn.disabled = false;
    submitBtn.textContent = "Update password";

    if (error) {
      resetCard.hidden = true;
      invalidCard.hidden = false;
      return;
    }

    resetCard.hidden = true;
    doneCard.hidden = false;
  });

  // If someone lands here without a valid recovery session (e.g. link
  // already used, expired, or the page was opened directly), Supabase
  // won't have a session — check for that up front.
  supabaseClient.auth.getSession().then(function (result) {
    if (!result.data.session) {
      resetCard.hidden = true;
      invalidCard.hidden = false;
    }
  });
})();
