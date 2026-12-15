{ lib }:
let
  ask = {
    postale = [ "send_email" ];

    # Meta Ads MCP write tools: each one asks first.
    # Names from Meta's ads-mcp-server tool docs, read 2026-11-18.
    ads-facebook = [
      "ads_activate_entity"
      "ads_boost_ig_post"
      "ads_catalog_create"
      "ads_catalog_create_feed_rule"
      "ads_catalog_create_product_feed"
      "ads_catalog_create_product_feed_upload_session"
      "ads_catalog_create_product_set"
      "ads_catalog_delete_product"
      "ads_catalog_event_source_connect"
      "ads_catalog_event_source_disconnect"
      "ads_catalog_product_create"
      "ads_catalog_product_feed_delete"
      "ads_catalog_product_feed_delete_rule"
      "ads_catalog_product_set_delete"
      "ads_catalog_update_catalog"
      "ads_catalog_update_feed_rule"
      "ads_catalog_update_product"
      "ads_catalog_update_product_feed"
      "ads_catalog_update_product_set"
      "ads_create_ad"
      "ads_create_ad_set"
      "ads_create_campaign"
      "ads_create_creative"
      "ads_create_custom_audience"
      "ads_create_upload_url"
      "ads_creative_create_image_variations"
      "ads_creative_delete"
      "ads_creative_update"
      "ads_creative_update_image_elements"
      "ads_creative_upload_local_image"
      "ads_creative_upload_media"
      "ads_dataset_create"
      "ads_dataset_update_automatic_matching"
      "ads_delete_custom_audience"
      "ads_delete_local_ad_image"
      "ads_duplicate_entity"
      "ads_experiment_abtest_create_test"
      "ads_experiment_abtest_update_test"
      "ads_experiment_lift_create_test"
      "ads_finalize_local_ad_image_upload"
      "ads_finalize_upload"
      "ads_pixel_event_create"
      "ads_pixel_event_delete"
      "ads_pixel_event_update"
      "ads_pixel_parameter_create"
      "ads_pixel_parameter_delete"
      "ads_pixel_parameter_update"
      "ads_update_custom_audience"
      "ads_update_custom_audience_users"
      "ads_update_entity"
    ];

    # Google Ads MCP (AdLoop): approve_change (the approval-card button) asks first.
    # confirm_and_apply doesn't: the ads-google skill gets one yes per batch in chat
    # (marketeer AGENTS.md). Checked in the adloop 0.41.2 wheel, 2026-11-18.
    ads-google = [
      "approve_change"
    ];

    # LinkedIn Ads MCP (liads-mcp-server): draft tools only store plans; the one
    # tool that changes LinkedIn asks first. Checked in liads-mcp-server b754705, 2026-11-26.
    ads-linkedin = [
      "confirm_and_apply"
    ];

    # Customer.io MCP deletes ask first. Writes don't: the copywriting skill
    # gets one yes for a whole build in chat (marketeer AGENTS.md).
    customerio = [
      "cio_delete_api"
    ];
  };
  deny = {
    postale-info = [ "send_email" ];

    # FirstPromoter MCP is read-only for us: every write tool is denied.
    # Names from docs.firstpromoter.com/mcp/tools, read 2026-11-18 (experimental
    # server; recheck the list when FirstPromoter adds tools).
    firstpromoter = [
      "accept_promoter"
      "add_promoter_to_campaign"
      "archive_promo_code"
      "assign_parent_promoter"
      "block_promoter"
      "create_campaign"
      "create_contest"
      "create_email"
      "create_product"
      "create_promo_code"
      "create_promoter"
      "create_reward"
      "delete_product"
      "get_more_tools"
      "hide_reward"
      "mark_commission_fulfilled"
      "mark_commission_unfulfilled"
      "move_promoter_to_campaign"
      "reject_promoter"
      "restore_promoter"
      "update_campaign"
      "update_email"
      "update_product"
      "update_promo_code"
      "update_promoter"
      "update_promoter_campaign"
      "update_reward"
    ];
  };

  # Claude Code uses the generated plugin's manifest name in tool IDs.
  claudeTools =
    rules:
    lib.concatLists (
      lib.mapAttrsToList (server: map (tool: "mcp__plugin_hm_${server}__${tool}")) rules
    );
in
{
  claude = {
    ask = claudeTools ask;
    deny = claudeTools deny ++ [
      "Read(//**/*.pem)"
      "Read(//**/.envrc.local)"
      "Read(//**/.secrets)"
      "Read(//**/.secrets.env)"
      "Read(//**/.xero-tokens.json)"
    ];
  };

  codex =
    lib.mapAttrs (_: tools: {
      tools = lib.genAttrs tools (_: {
        approval_mode = "prompt";
      });
    }) ask
    // lib.mapAttrs (_: tools: { disabled_tools = tools; }) deny;
}
