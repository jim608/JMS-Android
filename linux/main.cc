#include "my_application.h"

#include <string.h>

// SteamOS can also run JMS outside Gaming Mode. In a Flatpak the operating
// system inside the sandbox is the runtime, not the host.
static bool is_deck_session() {
  if (g_strcmp0(g_getenv("SteamDeck"), "1") == 0 ||
      g_getenv("JMS_DECK_ROOT") != nullptr ||
      g_strcmp0(g_getenv("JMS_DECK_PORTABLE"), "1") == 0 ||
      g_strcmp0(g_getenv("XDG_CURRENT_DESKTOP"), "gamescope") == 0 ||
      g_strcmp0(g_getenv("XDG_SESSION_DESKTOP"), "gamescope") == 0) {
    return true;
  }
  g_autofree gchar* release = nullptr;
  const char* os_path = g_file_test("/.flatpak-info", G_FILE_TEST_EXISTS)
                            ? "/run/host/os-release" : "/etc/os-release";
  return g_file_get_contents(os_path, &release, nullptr, nullptr) &&
         g_regex_match_simple("^VARIANT_ID=[\"']?steamdeck[\"']?$", release,
                              G_REGEX_MULTILINE, static_cast<GRegexMatchFlags>(0));
}

int main(int argc, char** argv) {
  // The portable launcher serializes instances and waits for its own child's
  // readiness signal. Forwarding to an unrelated running Flatpak loses it.
  gboolean new_instance = g_getenv("JMS_DECK_ROOT") != nullptr;
  bool handheld = false;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--newInstance") == 0) {
      new_instance = TRUE;
    } else if (strcmp(argv[i], "--handheld") == 0) {
      handheld = true;
    }
  }

  if (handheld || is_deck_session()) {
    // Keep an explicit process override for renderer A/B testing.
    g_setenv("JMS_DECK_COMPATIBILITY", "1", FALSE);
  }

  g_autoptr(MyApplication) app = my_application_new(new_instance);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
