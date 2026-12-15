# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class roles_profiles::profiles::worker {
  case $facts['os']['name'] {
    'Darwin': {
      # Engine precedence -- moving control out of vault, the same pattern as
      # taskcluster_version below. Prefer a role-owned TOP-LEVEL
      # `generic_worker_engine` (managed here in ronin role data) so flipping the
      # engine is a puppet change workers pick up on their next run, and so it can
      # be canaried on one role/host. Fall back to the legacy vault-provided
      # `worker.generic_worker_engine` for roles not yet migrated. The fallback is
      # lazy (only evaluated when the role key is unset) so it won't error once
      # vault's value is retired. NOTE: a `generic_worker_engine` nested under a
      # role's `worker:` hash does NOT count -- vault's `worker:` hash shadows it
      # (see the gecko_t_osx_1500_m_vms role data); it must be a top-level key.
      $role_generic_worker_engine = lookup('generic_worker_engine', Optional[String], 'first', undef)
      $generic_worker_engine = $role_generic_worker_engine ? {
        undef   => lookup('worker.generic_worker_engine'),
        default => $role_generic_worker_engine,
      }
      $task_user_password = $generic_worker_engine ? {
        'multiuser-static' => lookup('cltbld_user.unhashedpassword'),
        default            => undef,
      }

      # Taskcluster worker version precedence -- moving control out of vault.
      # Prefer a role-owned top-level `taskcluster_version` (managed here in
      # ronin role data) so a version bump is just a puppet change that workers
      # pick up on their next run. Fall back to the legacy vault-provided
      # `worker.taskcluster_version` for roles not yet migrated. The fallback is
      # lazy (only evaluated when the role key is unset) so it won't error once
      # vault's value is eventually retired.
      $role_taskcluster_version = lookup('taskcluster_version', Optional[String], 'first', undef)
      $taskcluster_version = $role_taskcluster_version ? {
        undef   => lookup('worker.taskcluster_version'),
        default => $role_taskcluster_version,
      }

      # Developer-ID-signed worker binaries, opt-in per role as
      # installed-binary-name => expected sha256. Mozilla signs only a subset of
      # the release assets, so this is a map rather than a boolean; an empty map
      # (the default) keeps every binary on the ad-hoc GitHub release asset.
      $signed_binaries = lookup('taskcluster_signed_binaries', Hash[String, String], 'first', {})

      # Where the worker binaries come from, opt-in per role: the GitHub repo
      # whose releases hold them, and a suffix for the asset names ('-catalina'
      # for the macOS 10.15 builds). TOP-LEVEL role keys for the same reason as
      # taskcluster_version above.
      $taskcluster_repo = lookup('taskcluster_repo', String, 'first', 'taskcluster/taskcluster')
      $taskcluster_asset_suffix = lookup('taskcluster_asset_suffix', String, 'first', '')

      # Worker binaries to ad-hoc sign, opt-in per role (amd64 multiuser hosts,
      # whose TCC grants are cdhash-anchored). TOP-LEVEL role key, as above.
      $adhoc_sign_binaries = lookup('taskcluster_adhoc_sign_binaries', Array[String], 'first', [])

      # Free-space floor for the between-tasks OS cache reclaim, opt-in per role.
      # Unset means the feature is absent entirely rather than merely inert, so a
      # role that does not ask for it gains no script, no sudoers rule and an
      # unchanged worker-runner.sh. Only the tart VM guests need it: they sit at
      # ~20 GiB headroom against generic-worker's 20 GiB requirement, where
      # sampled bare-metal testers have 89-154 GiB free.
      #
      # Deliberately a TOP-LEVEL role key, not `worker.reclaim_free_space_gb`.
      # secrets/vault.yaml is the highest-priority hierarchy level and it owns a
      # `worker:` hash; for a dotted key hiera resolves the root key from the first
      # source that has it and then traverses, so vault's hash wins outright and any
      # sub-key that exists only in role data is invisible. #1329 shipped with the
      # lookup under `worker.` and silently compiled the whole feature out. Same
      # reason `taskcluster_version` above is read from the top level.
      $reclaim_free_space_gb = lookup('reclaim_free_space_gb', Optional[Integer], 'first', undef)

      # End-of-task action. 'halt' powers the guest off after each task so the
      # host's tartworker daemon reclones a fresh VM (per-task reversion, bug
      # 2071007); it is safe ONLY on the tart VM guests. Every other role must
      # keep the default 'reboot'. Top-level role key for the same reason as
      # reclaim_free_space_gb above: a `worker.` sub-key would be shadowed by
      # vault's `worker:` hash and silently ignored.
      $post_task_action = lookup('post_task_action', Enum['reboot', 'halt'], 'first', 'reboot')

      # Clear Firefox's Metal shader caches between tasks, opt-in per role. A warm
      # Metal cache costs ~500ms on the first shader compile and lands as
      # cold-pageload regressions on canvas pages (bug 2072152); only the Intel
      # 14.70 testers show it, so this is not a fleet default.
      #
      # TOP-LEVEL role key, not `worker.purge_metal_shader_cache`, for the same
      # reason as the two lookups above: secrets/vault.yaml is the highest-priority
      # hierarchy level and owns a `worker:` hash, and for a dotted key hiera
      # resolves the root key from the first source that has it and then traverses,
      # so vault's hash wins and a sub-key present only in role data is invisible.
      $purge_metal_shader_cache = lookup('purge_metal_shader_cache', Boolean, 'first', false)

      # Clear the task user's Firefox Application Support between tasks, opt-in per
      # role (bug 2046807). Top-level role key for the same reason as the lookups
      # above.
      $purge_firefox_app_support = lookup('purge_firefox_app_support', Boolean, 'first', false)

      # Turn off live logs, opt-in per role (set on the level 3 roles). TOP-LEVEL
      # role key for the same reason as the lookups above.
      $disable_livelog = lookup('disable_livelog', Boolean, 'first', false)

      # generic-worker's free-space floor before claiming a task, raised on the
      # builder roles. TOP-LEVEL role key for the same reason as the lookups above.
      $required_disk_space_mb = lookup('required_disk_space_mb', Integer, 'first', 20480)

      class { 'worker_runner':
        taskcluster_version       => $taskcluster_version,
        signed_binaries           => $signed_binaries,
        taskcluster_repo          => $taskcluster_repo,
        taskcluster_asset_suffix  => $taskcluster_asset_suffix,
        adhoc_sign_binaries       => $adhoc_sign_binaries,
        provider_type             => lookup('worker.provider_type'),
        root_url                  => 'https://firefox-ci-tc.services.mozilla.com',
        client_id                 => lookup('worker.client_id'),
        access_token              => lookup('worker.access_token'),
        worker_pool_id            => lookup('worker.worker_pool_id'),
        worker_group              => lookup('worker.worker_group'),
        worker_id                 => lookup('worker.worker_id'),
        generic_worker_engine     => $generic_worker_engine,
        idle_timeout_secs         => lookup('worker.idle_timeout_secs'),
        task_user_password        => $task_user_password,
        reclaim_free_space_gb     => $reclaim_free_space_gb,
        post_task_action          => $post_task_action,
        purge_metal_shader_cache  => $purge_metal_shader_cache,
        purge_firefox_app_support => $purge_firefox_app_support,
        disable_livelog           => $disable_livelog,
        required_disk_space_mb    => $required_disk_space_mb,
      }

      include vault_agent::absent
      # TODO: don't assume these are need with all workers. break out into another profile?
      include mercurial::system_hgrc
      include mercurial::ext::robustcheckout
    }
    default: {
      fail("${facts['os']['name']} not supported")
    }
  }
}
