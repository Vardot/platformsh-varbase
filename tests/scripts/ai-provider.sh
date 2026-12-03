# The default AI provider for the functional tests, sourced by the job that
# installs the site, AFTER the AI recipes are applied. The same file in Varbase
# Project Template, Varbase Starter and The Rightup: copy it unchanged.
#
# Set before sourcing it: DRUSH (drush for the site), DR (core's recipe
# runner), DRUPAL_CMS_AI (the drupal_cms_ai recipe path), AI_RECIPES (the AI
# recipe paths to apply again once amazee.ai answers) and SETTINGS_PHP.
#
# Varbase AI Base applies Drupal CMS AI, which sets up an amazee.ai trial.
# A provider counts as ready only when a real chat call to it answers: a trial
# key can be issued and set as the default while amazee.ai refuses every call
# (an exhausted trial budget, auth or network). When no call answers, the AI
# module's Echo test provider takes the operations amazee.ai would have, and
# the amazee.ai key is cleared so no page asks amazee.ai for its models.
# Echo answers XTRUE to a one-message chat through an ai_test mock result, so
# a validator that asks for an XTRUE/XFALSE verdict (Varbase AI Safety's image
# check) passes instead of refusing every upload. Other Echo replies are
# placeholders either way.
# Exports AI_PROVIDER: amazeeio or echoai.

ai_default() {
  $DRUSH php:eval "echo \Drupal::config('ai.settings')->get('default_providers.$1.provider_id');"
}

# One short real chat call to the default chat provider and model. Prints ok,
# or the reason it failed. Never prints a key.
ai_probe() {
  timeout 90 $DRUSH php:eval '$d = \Drupal::service("ai.provider")->getDefaultProviderForOperationType("chat"); if (empty($d["provider_id"]) || empty($d["model_id"])) { echo "no default chat model"; return; } try { $in = new \Drupal\ai\OperationType\Chat\ChatInput([new \Drupal\ai\OperationType\Chat\ChatMessage("user", "Reply with the word OK.")]); $out = \Drupal::service("ai.provider")->createInstance($d["provider_id"])->chat($in, $d["model_id"], ["ai_provider_probe"]); echo trim((string) $out->getNormalized()->getText()) === "" ? "empty reply" : "ok"; } catch (\Throwable $e) { echo substr(preg_replace("/\s+/", " ", get_class($e) . ": " . $e->getMessage()), 0, 200); }' 2>/dev/null || echo "no answer in 90 seconds"
}

ai_ready() {
  [ -n "$(ai_default chat)" ] && [ -n "$(ai_default embeddings)" ] || return 1
  AI_PROBE=$(ai_probe)
  echo "AI provider probe ($(ai_default chat)): $AI_PROBE"
  [ "$AI_PROBE" = "ok" ]
}

# The trial signup can fail for a moment on amazee.ai's side: two more tries,
# and when one works, the AI recipes again so they apply in full.
for try in 2 3; do
  if ai_ready; then break; fi
  sleep 30
  $DRUSH cache:rebuild
  $DR recipe "$DRUPAL_CMS_AI" || true
  $DRUSH cache:rebuild
  if ai_ready; then
    for r in $AI_RECIPES; do $DR recipe "$r" || true; $DRUSH cache:rebuild; done
  fi
done

if ! ai_ready; then
  echo "################################################################"
  echo "# amazee.ai unavailable (${AI_PROBE:-no default chat model}): running with the Echo test provider"
  echo "################################################################"
  # Echo lives in the AI module's tests folder.
  chmod u+w "$(dirname "$SETTINGS_PHP")" "$SETTINGS_PHP"
  echo "\$settings['extension_discovery_scan_tests'] = TRUE;" >> "$SETTINGS_PHP"
  $DRUSH cache:rebuild
  $DRUSH pm:enable ai_test -y
  # The operations amazee.ai sets up. Not moderation: Echo flags everything.
  # With no key, amazee.ai is not usable, so no page asks it for models.
  $DRUSH php:eval '$c = \Drupal::configFactory()->getEditable("ai.settings"); foreach (["chat", "chat_with_tools", "chat_with_structured_response", "chat_with_complex_json", "chat_with_image_vision", "translate_text", "embeddings", "text_to_image"] as $op) { $c->set("default_providers.$op", ["provider_id" => "echoai", "model_id" => "gpt-test"]); } $c->save(); $a = \Drupal::configFactory()->getEditable("ai_provider_amazeeio.settings"); if (!$a->isNew()) { $a->set("api_key", "")->save(); }'
  # A verdict for validators: XTRUE to any one-message chat.
  $DRUSH php:eval '$s = \Drupal::entityTypeManager()->getStorage("ai_mock_provider_result"); if (!$s->loadByProperties(["label" => "Validator verdict: XTRUE"])) { $s->create(["label" => "Validator verdict: XTRUE", "operation_type" => "chat", "mock_enabled" => TRUE, "sleep_time" => 0, "request" => \Drupal\Component\Serialization\Yaml::encode(["messages" => [[]], "debug_data" => [], "chat_tools" => NULL, "chat_structured_json_schema" => [], "chat_strict_schema" => FALSE]), "response" => \Drupal\Component\Serialization\Yaml::encode(["normalized" => ["role" => "assistant", "text" => "XTRUE", "images" => [], "remote_files" => [], "tools" => NULL, "tool_id" => NULL, "timestamp" => NULL], "rawOutput" => [], "metadata" => []])])->save(); }'
  $DRUSH cache:rebuild
  if [ "$(ai_default chat)" != "echoai" ] || [ "$(ai_probe)" != "ok" ]; then echo "Could not set up the Echo test provider."; return 1; fi
fi
AI_PROVIDER=$(ai_default chat)
export AI_PROVIDER
echo "Default AI provider: $AI_PROVIDER (chat), $(ai_default embeddings) (embeddings)"
