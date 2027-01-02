#!/usr/bin/env bash
set -euo pipefail

# Default release runs ask the solver to recheck every query. Only opt in
# to V's trusted exact-query cache when iterating locally.
scope=full
if [[ ${1:-} == --core || ${1:-} == --recovery || ${1:-} == --sequences ]]; then
    scope=${1#--}
    shift
fi
proof_cache=
if [[ $# == 2 && $1 == --cache-dir && -n $2 && $2 != -* ]]; then
    proof_cache=$2
    shift 2
fi
if [[ $# != 0 ]]; then
    echo "Usage: bash scripts/verify.sh [--core|--recovery|--sequences] [--cache-dir TRUSTED_DIRECTORY]" >&2
    exit 2
fi

# Check every platform's source, including adapters excluded on this host.
sources=()
while IFS= read -r -d '' source; do
    sources+=("$source")
done < <(find hashish cmd sdk examples/extensions -name '*.v' ! -name '*_test.v' -print0)
LC_ALL=C awk -f scripts/check-boundaries.awk "${sources[@]}"

# Select files explicitly. V rejects a platform-specific input which would
# otherwise be silently omitted from a directory on a different OS.
shopt -s dotglob
# V can check a function without generating a single obligation. Require a
# proved postcondition for each checked function, in addition to V's strict
# exit status for skips, counterexamples, unknowns and solver failures.
verify_module() {
    if [[ -n $proof_cache ]]; then
        set -- --cache-dir "$proof_cache" "$@"
    fi
    # Z3 4.8.12 can exhaust the default million units proving the
    # page_destination bounds in the full module or image_wire_step in
    # the composed module. Use the same finite budget for every scope.
    # An unknown, skip, counterexample or missing postcondition still fails.
    # Keep the full trace locally. In Actions, thousands of proved lines
    # obscure the failed function and can exceed the job log download limit.
    # Process every result for coverage, including suppressed successes.
    .tools/v/v verify --resource-limit 2000000 "$@" 2>&1 | awk '
    BEGIN { ci = ENVIRON["GITHUB_ACTIONS"] == "true" }
    !ci || !/:[0-9]+:[0-9]+: proved / { print }
    ci && / (not proved|can fail) in `[[:alnum:]_.]+`$/ {
        parts = split($0, names, "`")
        name = names[parts - 1]
        if (name ~ /^[[:alnum:]_.]+$/ && !(name in failures)) {
            failures[name] = 1
            print "::error::Contract failed in " name
        }
    }
    /: proved postcondition of / {
        split($0, fields, "`")
        if (!(fields[2] in proved)) {
            proved[fields[2]] = 1
            covered++
        }
    }
    /^[0-9]+ proved, 0 disproved, 0 unknown; [0-9]+ functions checked; 0 skipped;/ {
        checked = $7
    }
    END {
        if (!checked || checked != covered) {
            print "Expected a proved postcondition for every contract function. Covered " (covered+0) " functions." > "/dev/stderr"
            exit 1
        }
    }
'
}

# Cross-process models exercise the production decision functions together.
# Put copies in one disposable V module to make private worker gates visible.
# Production obligations rechecked here are not new proof coverage.
verify_sequences() (
    echo "Checking recovery and transport sequences, including shared dependencies"
    local dir
    dir=$(mktemp -d)
    trap 'rm -f "$dir"/*.v && rmdir "$dir"' EXIT
    cp hashish/internal/contracts/{chord,chord_link,connection,follow,retry,retry_checkpoint,recovery,cancellation,handles,deferred,completion,overflow_recovery,wake,attachments,tool_loop,tool_recovery,partial,queued_reset,compaction_policy,summary_pressure,session_tails,memory,journal,pi_sqlite,store_adapter,archive,backup,roster,signals,task_session,task_timers,turns,turn_summary,conversation,provider_events,telemetry_link,durable_signals,mcp_catalog,mcp_peers,mcp_files,mcp_workspace,mcp_oauth,mcp_sign_in,mcp_settings,mcp_route,mcp_source,mcp_failure,mcp_keeper,mcp_guard,chord_worker,worker_route,runner_recovery,runner_process,runner_held,runner_idle,runner_files,plugin_worker,worker_base,plugin_rollout,plugin_origin,plugin_sources,segmentation,git_review,git_pane,git_comments,git_reader,image_fit,invitation,device_pair,codemode,terminal_consent,terminal_stream,terminal_recovery,terminal_calls,terminal_display,terminal_ui,terminal_machine,terminal_colors,terminal_pane,terminal_client,host_bridge,relay_access,service,migration,model_policy,cache_warming,live_steps,transcript_live,transcript_views,transcript_senders,transcript_figures,readmarks,transcript_arrivals,transcript_reader,transcript_parts,page_order,page_host,page_paint,page_links,page_commands,page_sheets,page_workspace,move_report,move_dialog,transcript_text,personal_preferences,personal_panel,web_language,facet,slot_access,jsonl_history,jsonl_scan,plugin_policy,plugin_selection,surfaces,catalog_messages,session_search,workspace,file_lookup,file_server,file_upload,file_open,file_suggestions,mention,environment,subagents,subagent_replies,subagent_scripts,coding,coding_route,coding_area,plugin_registries,plugin_testing,fixture_models,worker_edits,fixture_bases,facet_loading,facet_imports,facet_generated,facet_exit,facet_compiler,facet_web,dashboard,pane_access,thing_testing,thing_recovery,thing_calls,thing_records,people,workspace_roles,session_grants,row_settings,fact_views,workspace_authority,workspace_archive,workspace_removal,page_incidents,page_collector,removed_persons,workspace_creation,creation_rules,keyed_make,pending_make,making_rules,composite,item_lists,sharing,share_details,session_info,context_tools,search_delivery,board,board_host,board_worker,board_page,plugin_failures,source_control,source_publication,plugin_owner,plugin_agent,plugin_deployment,product_page,page_forms,pane_host,request_rules,request_privacy,request_delivery,request_elevation,request_thing,group_actions,group_watch,plugin_rosters,invite_links,item_access,party_actions,fixture_agent,fixture_transport,link_payload,backup_stream,fixture_holds,fixture_streams,session_route,session_recovery,session_choices,session_composition,fixture_pages,preference_choice,agent_mail,home,frame_messages,source_views,settings_watch,settings_native,control_status,oauth_return,sign_in,sign_in_page,public_address,address_settings,prompt_files,shortcut,tool_switches,model_calls,model_panel,session_start,session_providers,interface_kits,provider_members,ordered_rows,picker,vault_keys,vault_selection,vault_records,vault_bindings,folder_installs,case_waits,case_sites,frame_gate,source_resolution,private_ports,browser_session,browser_controls,page_renders,page_media,page_edit,page_world,ssh_access,pi_events,tui_isolation,access,broker,rbac,references,tool_replay,review_host,documents,document_worker,document_reader,prompt_upload,document_fences,registry,job,document_store,tool_output,remote,layout,attempts,stream_metrics,durable}.v "$dir/"
    sed '1s/^module extension$/module contracts/' sdk/extension/retry_decisions.v > "$dir/retry_decisions.v"
    sed '1s/^module main$/module contracts/' examples/extensions/local-model/stream_decisions.v > "$dir/stream_decisions.v"
    sed -e '1s/^module main$/module contracts/' -e 's|^// verify ||' cmd/vroom_slots/page_slots.v > "$dir/page_slots.v"
    sed -e '1s/^module main$/module contracts/' -e 's|^// verify ||' cmd/vroom_tabs/tabs.v > "$dir/tabs.v"
    sed -e '1s/^module main$/module contracts/' -e 's|^// verify ||' cmd/vroom_viewport/decisions.v > "$dir/viewport.v"
    sed -e '1s/^module main$/module contracts/' -e 's|^// verify ||' cmd/vroom_entries/choices.v > "$dir/entry_choices.v"
    sed -e '1s/^module main$/module contracts/' -e 's|^// verify ||' cmd/vroom_reader/choices.v > "$dir/reader_choices.v"
    sed -e '1s/^module main$/module contracts/' -e 's|^// verify ||' cmd/vroom_prompt/choices.v > "$dir/prompt_choices.v"
    sed -e '1s/^module main$/module contracts/' -e 's|^// verify ||' cmd/vroom_canvas/reading.v > "$dir/reading.v"
    sed '1s/^module main$/module contracts/' cmd/vroom_indexeddb/indexeddb.v > "$dir/indexeddb.v"
    sed '1s/^module main$/module contracts/' cmd/vroom_files/file_panel.v > "$dir/file_panel.v"
    sed '1s/^module main$/module contracts/' cmd/vroom_reader/transcript_progress.v > "$dir/transcript_progress.v"
    sed '1s/^module main$/module contracts/' cmd/vroom_cloudflare/worker_storage.v > "$dir/worker_storage.v"
    sed '1s/^module main$/module contracts/' cmd/vroom_reader/model_choice.v > "$dir/model_choice.v"
    cp test/verification/{transport,policy,delay,completions,retained,memory_race,journal_steps,sqlite_steps,store_steps,document_steps,registry_steps,job_steps,persistence_steps,output_steps,remote_steps,layout_steps,attempt_steps,stream_steps,cancel_steps,handle_steps,partial_steps,reset_steps,budget_steps,tail_steps,archive_steps,backup_steps,roster_steps,task_session_steps,turn_steps,turn_summary_steps,conversation_steps,provider_steps,telemetry_steps,signal_steps,mcp_catalog_steps,mcp_peer_steps,mcp_file_steps,mcp_workspace_steps,mcp_oauth_steps,mcp_sign_in_steps,mcp_settings_steps,mcp_route_steps,mcp_source_steps,mcp_failure_steps,mcp_keeper_steps,mcp_guard_steps,worker_process_steps,plugin_worker_steps,worker_base_steps,rollout_steps,source_steps,segment_steps,git_steps,image_steps,invitation_steps,device_pair_steps,codemode_steps,terminal_consent_steps,terminal_stream_steps,terminal_recovery_steps,terminal_call_steps,terminal_display_steps,terminal_ui_steps,terminal_machine_steps,terminal_colors_steps,terminal_pane_steps,bridge_steps,service_steps,migration_steps,model_policy_steps,live_step_sequences,personal_steps,personal_panel_steps,web_language_steps,facet_steps,page_slot_steps,viewport_steps,transcript_steps,arrival_steps,reader_steps,transcript_progress_steps,transcript_view_steps,transcript_sender_steps,composer_steps,figure_steps,model_pick_steps,entry_navigation_steps,part_steps,page_order_steps,page_host_steps,page_paint_steps,page_link_steps,page_command_steps,page_sheet_steps,page_workspace_steps,move_report_steps,move_dialog_steps,indexeddb_steps,cloudflare_steps,policy_apply_steps,surface_steps,catalog_message_steps,search_steps,workspace_steps,file_lookup_steps,file_server_steps,file_upload_steps,file_open_steps,file_suggestion_steps,cache_warming_steps,fixture_base_steps,file_panel_steps,mention_steps,environment_steps,subagent_steps,coding_steps,coding_route_steps,coding_area_steps,registries_steps,fixture_steps,fixture_model_steps,worker_edit_steps,facet_loading_steps,facet_import_steps,facet_generated_steps,facet_exit_steps,facet_compiler_steps,facet_web_steps,pane_access_steps,tab_steps,thing_testing_steps,thing_recovery_steps,thing_call_steps,thing_record_steps,people_steps,workspace_role_steps,session_grant_steps,row_setting_steps,fact_view_steps,workspace_authority_steps,workspace_archive_steps,workspace_removal_steps,page_incident_steps,workspace_creation_steps,creation_rules_steps,keyed_make_steps,pending_make_steps,making_rules_steps,composite_steps,item_list_steps,sharing_steps,share_detail_steps,session_info_steps,context_tool_steps,search_delivery_steps,board_steps,board_host_steps,board_worker_steps,board_page_steps,plugin_failure_steps,source_control_steps,source_publication_steps,plugin_owner_steps,plugin_agent_steps,plugin_deployment_steps,product_page_steps,page_form_steps,pane_host_steps,request_rule_steps,request_privacy_steps,request_delivery_steps,request_elevation_steps,request_thing_steps,group_action_steps,group_watch_steps,plugin_roster_steps,invite_link_steps,item_access_steps,party_action_steps,fixture_agent_steps,fixture_transport_steps,link_payload_steps,backup_stream_steps,fixture_holds_steps,fixture_streams_steps,session_route_steps,session_recovery_steps,session_choice_steps,session_composition_steps,fixture_pages_steps,preference_choice_steps,agent_mail_steps,home_steps,frame_messages_steps,source_views_steps,control_steps,oauth_return_steps,sign_in_steps,sign_in_page_steps,address_steps,address_settings_steps,prompt_file_steps,shortcut_steps,tool_switch_steps,model_call_steps,model_panel_steps,session_start_steps,session_provider_steps,runner_steps,runner_process_steps,runner_held_steps,runner_idle_steps,runner_file_steps,kit_steps,provider_member_steps,ordered_row_steps,picker_steps,vault_key_steps,vault_rotation_steps,install_steps,wait_steps,case_site_steps,frame_steps,resolution_steps,port_steps,browser_steps,browser_control_steps,page_render_steps,page_media_steps,page_edit_steps,page_world_steps,ssh_steps,pi_event_steps,isolation_steps,capability_steps,review_steps,git_pane_steps,git_comments_steps,git_reader_steps,prompt_steps}.v "$dir/"
    verify_module "$dir"/*.v
)

if [[ $scope == sequences ]]; then
    verify_sequences
    exit 0
fi

if [[ $scope == core ]]; then
    echo "Focused proof run for access, broker, security rules and workflow execution"
    verify_module hashish/internal/contracts/{access,broker,extensions,rbac,role_commands,invitation,device_pair,backup,roster,rules,graph,messaging,routing,workflow}.v
    exit 0
fi

if [[ $scope == recovery ]]; then
    echo "Focused proof run for durable recovery, transport and Vroom acknowledgement"
    verify_module hashish/internal/contracts/{durable,completion,recovery,retry,retry_checkpoint,deferred,cancellation,handles,wake,overflow_recovery,summary_draft,jsonl,jsonl_commit,jsonl_history,jsonl_scan,chord,chord_link,channel,connection,transport,follow,vroom,attachments,tool_loop,tool_recovery,partial,queued_reset,compaction_policy,summary_pressure,session_tails,memory,journal,pi_sqlite,store_adapter,archive,backup,roster,signals,task_session,task_timers,turns,turn_summary,conversation,provider_events,telemetry_link,durable_signals,mcp_catalog,mcp_peers,mcp_files,mcp_workspace,mcp_oauth,mcp_sign_in,mcp_settings,mcp_route,mcp_source,mcp_failure,mcp_keeper,mcp_guard,chord_worker,worker_route,runner_recovery,runner_process,runner_held,runner_idle,runner_files,plugin_worker,worker_base,plugin_rollout,plugin_origin,plugin_sources,codemode,terminal_consent,terminal_stream,terminal_recovery,terminal_calls,terminal_display,terminal_ui,terminal_machine,terminal_colors,terminal_pane,terminal_client,host_bridge,relay_access,service,migration,model_policy,cache_warming,live_steps,transcript_live,readmarks,transcript_arrivals,transcript_reader,transcript_parts,page_order,page_host,page_paint,page_links,page_commands,page_sheets,page_workspace,move_report,move_dialog,transcript_text,personal_preferences,personal_panel,web_language,facet,slot_access,plugin_policy,surfaces,catalog_messages,session_search,workspace,file_lookup,file_server,file_upload,file_open,file_suggestions,mention,environment,subagents,subagent_replies,subagent_scripts,coding,coding_route,coding_area,plugin_registries,plugin_testing,fixture_models,worker_edits,fixture_bases,facet_loading,facet_imports,facet_generated,facet_exit,facet_compiler,facet_web,dashboard,pane_access,thing_testing,thing_recovery,thing_calls,thing_records,people,workspace_roles,session_grants,row_settings,fact_views,workspace_authority,workspace_archive,workspace_removal,page_incidents,page_collector,removed_persons,workspace_creation,creation_rules,keyed_make,pending_make,making_rules,composite,item_lists,sharing,share_details,session_info,context_tools,search_delivery,board,board_host,board_worker,board_page,plugin_failures,source_control,source_publication,plugin_owner,plugin_agent,plugin_deployment,product_page,page_forms,pane_host,request_rules,request_privacy,request_delivery,request_elevation,request_thing,group_actions,group_watch,plugin_rosters,invite_links,item_access,party_actions,fixture_agent,fixture_transport,link_payload,backup_stream,fixture_holds,fixture_streams,session_route,session_recovery,session_choices,session_composition,fixture_pages,preference_choice,agent_mail,home,frame_messages,source_views,settings_watch,settings_native,control_status,oauth_return,sign_in,sign_in_page,public_address,address_settings,prompt_files,shortcut,tool_switches,model_calls,model_panel,session_start,session_providers,interface_kits,provider_members,ordered_rows,picker,vault_keys,vault_selection,vault_records,vault_bindings,folder_installs,case_waits,case_sites,frame_gate,source_resolution,private_ports,browser_session,browser_controls,page_renders,page_media,page_edit,page_world,ssh_access,pi_events,tui_isolation,review_host,documents,document_worker,document_reader,prompt_upload,document_fences,registry,job,document_store,tool_output,remote,layout,attempts,stream_metrics}.v
    verify_module sdk/extension/retry_decisions.v
    verify_module examples/extensions/local-model/stream_decisions.v
    verify_module cmd/vroom_indexeddb/indexeddb.v
    verify_module cmd/vroom_files/file_panel.v
    verify_module cmd/vroom_reader/transcript_progress.v
    verify_module cmd/vroom_cloudflare/worker_storage.v
    exit 0
fi

verify_module hashish/internal/contracts/*.v
verify_module sdk/extension/retry_decisions.v
verify_module examples/extensions/local-model/stream_decisions.v
verify_module examples/extensions/new-domain/routing/routing.v

# This V revision accepts ensures in the verifier and rejects it in the
# WebAssembly backend. Enable just the marked postconditions on the same
# function bodies that build-vroom-canvas.v compiles.
review_dir=$(mktemp -d)
# This private directory contains only generated V inputs. Include all
# of them as the browser proof set grows, just like verify_sequences.
trap 'rm -f "$review_dir"/*.v && rmdir "$review_dir"' EXIT
sed 's|^// verify ||' cmd/vroom_canvas/reviews.v > "$review_dir/reviews.v"
verify_module "$review_dir/reviews.v"
sed 's|^// verify ||' cmd/vroom_canvas/reading.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_session/choices.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_mentions/choices.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_prompt/choices.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_facets/choices.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_slots/page_slots.v > "$review_dir/page_slots.v"
verify_module "$review_dir/page_slots.v"
sed 's|^// verify ||' cmd/vroom_tabs/tabs.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_viewport/decisions.v > "$review_dir/choices.v"
sed 's|^// verify ||' cmd/vroom_entries/choices.v > "$review_dir/entry_choices.v"
verify_module "$review_dir/choices.v" "$review_dir/entry_choices.v"
sed 's|^// verify ||' cmd/vroom_reader/choices.v > "$review_dir/choices.v"
verify_module "$review_dir/choices.v"
verify_module cmd/vroom_indexeddb/indexeddb.v
verify_module cmd/vroom_files/file_panel.v
verify_module cmd/vroom_reader/{transcript_progress,model_choice}.v
verify_module cmd/vroom_cloudflare/worker_storage.v
verify_sequences
