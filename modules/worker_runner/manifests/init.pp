# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

class worker_runner (
    Pattern[/^\d+\.\d+\.\d+$/] $taskcluster_version,
    Enum['aws', 'azure', 'google', 'standalone', 'static'] $provider_type,
    String $root_url,
    String $data_dir                                                       = '/opt/worker',
    String $task_user                                                      = 'cltbld',
    Optional[String] $task_user_password                                   = undef,
    Enum['simple', 'multiuser', 'multiuser-static'] $generic_worker_engine = 'multiuser',
    # used by standalone
    Optional[String] $client_id                                            = undef,
    Optional[String] $access_token                                         = undef,
    # used by static
    Optional[String] $provider_id                                          = undef,
    Optional[String] $static_secret                                        = undef,
    # used by both standalone and static
    Optional[String] $worker_pool_id                                       = undef,
    Optional[String] $worker_group                                         = undef,
    Optional[String] $worker_id                                            = undef,
    Optional[Hash] $provider_metadata                                      = undef,
    Optional[Hash] $worker_location                                        = undef,
    Optional[Integer] $idle_timeout_secs                                   = undef,
    # Developer-ID-signed binaries to install instead of the ad-hoc release
    # assets, as installed-binary-name => expected sha256. Opt-in per role;
    # anything not listed keeps the normal ad-hoc GitHub release path.
    Hash[String, String] $signed_binaries                                  = {},
    # GitHub repo whose releases the binaries come from, and a suffix appended
    # to each asset name: '-catalina' selects the macOS 10.15 builds
    # (<binary>-darwin-amd64-catalina). Staging can point the repo at
    # taskcluster/staging-releases to test a staging release.
    String $taskcluster_repo                                               = 'taskcluster/taskcluster',
    String $taskcluster_asset_suffix                                       = '',
    # Binaries to ad-hoc sign (in the download cache) so the cdhash-anchored TCC
    # grants apply to them; Go signs only arm64 macOS binaries itself.
    Array[String] $adhoc_sign_binaries                                     = [],
    # Free space on / in whole GB below which reclaim_worker_caches.sh purges the
    # Rosetta and CoreSymbolication caches between tasks. Must stay above
    # generic-worker's requiredDiskSpaceMegabytes (20480, i.e. 20 GiB) with room
    # for a task's own footprint, or the worker still hits exit 69 before the
    # reclaim gets a chance to run. Purging is not free -- see the script -- so
    # this is a floor to stay off, not a target to sit at.
    #
    # undef (the default) disables the feature outright: no script is installed,
    # no sudoers rule is granted, and worker-runner.sh renders without the call.
    # Opt in per role. Only the tart VM guests need it -- their 87 GiB volume over
    # a ~74 GB image baseline leaves ~20 GiB headroom, where sampled bare-metal
    # testers sit at 89-154 GiB free with caches of 1-3 GB rather than 12-29 GB.
    Optional[Integer] $reclaim_free_space_gb                                = undef,
    # End-of-task action for the worker-runner wrapper. 'reboot' (the default) is
    # correct for every physical host and Windows role: they reboot in place
    # between tasks. 'halt' is for tart VM GUESTS ONLY, doing per-task reversion
    # (bug 2071007): the guest powers OFF after each task so the HOST's tartworker
    # KeepAlive daemon relaunches its wrapper, which reclones a fresh guest before
    # the next `tart run`. An in-guest reboot would restart the guest OS without
    # `tart run` ever exiting, so it would never trigger the host-side reclone --
    # halt is what makes the VM power off and the wrapper fire.
    #
    # NEVER set 'halt' on a physical host: it would power the machine off with
    # nothing to turn it back on. Gated to the guest role only; default reboot.
    Enum['reboot', 'halt'] $post_task_action                                = 'reboot',
    # Clear Firefox's Metal shader caches out of the task user's Darwin cache dir
    # at every worker start. Loading a populated Metal cache costs ~500ms on the
    # first shader compile, which shows up as cold-pageload regressions on canvas
    # pages (bug 2072152). Only the Intel 14.70 testers exhibit it -- the arm64
    # 15.x testers do not -- and clearing a cache that is not slow to load only
    # throws away work, so this is opt-in per role rather than a fleet default.
    #
    # false (the default) renders worker-runner.sh exactly as it did before this
    # landed.
    Boolean $purge_metal_shader_cache                                      = false,
    # Remove the task user's ~/Library/Application Support/Firefox at every worker
    # start. With a task user that persists across tasks it accumulates profiles,
    # and background task profiles stamped by a version-bump try push make every
    # later task on the host fail downgrade protection (bug 2046807).
    #
    # false (the default) renders worker-runner.sh exactly as it did before this
    # landed.
    Boolean $purge_firefox_app_support                                     = false,
    # Point generic-worker's livelog at /bin/false so no live log is served.
    # Level 3 workers shouldn't expose live logs; this matches the
    # linux-d2g-trusted pools in fxci-config. generic-worker treats livelog as
    # best effort, so tasks still run and upload live_backing.log as usual. Used
    # instead of enableLiveLog because that key only exists from v77.0.0 and
    # older generic-workers reject unknown config keys.
    Boolean $disable_livelog                                               = false,
    # generic-worker's requiredDiskSpaceMegabytes: free space it must see before
    # claiming a task, evicting directory caches to get there. Builders raise it
    # because 20 GiB is less than a large build writes: m4-122 kept ~93 GB of
    # checkout caches, started tasks with ~36 GB free so nothing was ever
    # evicted, and custom-car/plain builds died with "No space left on device".
    # Every host must be able to reach the floor by evicting caches alone, or
    # it exits 69 with "nothing left to delete".
    Integer $required_disk_space_mb                                        = 20480,
    # TODO: implement more worker config parameters
    # WorkerConfig parameters
    # Optional[String] $availabilityZone                 = undef,
    # Optional[String] $cachesDir                        = undef,
    # Optional[String] $certificate                      = undef,
    # Optional[String] $checkForNewDeploymentEverySecs   = undef,
    # Optional[String] $cleanUpTaskDirs                  = undef,
    # Optional[String] $deploymentId                     = undef,
    # Optional[String] $disableReboots                   = undef,
    # Optional[String] $downloadsDir                     = undef,
    # Optional[String] $instanceID                       = undef,
    # Optional[String] $instanceType                     = undef,
    # Optional[String] $livelogExecutable                = undef,
    # Optional[String] $numberOfTasksToRun               = undef,
    # Optional[String] $privateIP                        = undef,
    # Optional[String] $provisionerId                    = undef,
    # Optional[String] $publicIP                         = undef,
    # Optional[String] $region                           = undef,
    # Optional[String] $requiredDiskSpaceMegabytes       = undef,
    # Optional[String] $runAfterUserCreation             = undef,
    # Optional[String] $runTasksAsCurrentUser            = undef,
    # Optional[String] $sentryProject                    = undef,
    # Optional[String] $shutdownMachineOnIdle            = undef,
    # Optional[String] $shutdownMachineOnInternalError   = undef,
    # Optional[String] $taskclusterProxyExecutable       = undef,
    # Optional[String] $taskclusterProxyPort             = undef,
    # Optional[String] $tasksDir                         = undef,
    # Optional[String] $workerGroup                      = undef,
    # Optional[Hash]   $workerTypeMetaData               = undef,
    # Optional[String] $wstAudience                      = undef,
    # Optional[String] $wstServerURL                     = undef,
) {

    if $provider_type == 'standalone' {
        if ! $client_id or ! $access_token {
            fail("[${module_name}] provider type standalone requires client_id and access_token")
        }
    }
    if $provider_type == 'static' {
        if ! $provider_id or ! $static_secret {
            fail("[${module_name}] provider type static requires provider id and static_secret")
        }
    }
    if $provider_type == 'standalone' or $provider_type == 'static'{
        if ! $worker_pool_id or ! $worker_group or ! $worker_id {
            fail("[${module_name}] provider type standalone or static require worker_pool_id, worker_group, and worker_id")
        }
    }

    $task_dir                = "${data_dir}/tasks"
    $cache_dir               = "${data_dir}/cache"
    $downloads_dir           = "${data_dir}/downloads"
    $log_dir                 = "${data_dir}/logs"
    $gw_root_dir             = '/var/root'
    $worker_runner_conf      = "${data_dir}/worker-runner-config.yaml"
    $ed25519_signing_key     = "${data_dir}/generic-worker.ed25519.signing.key"

    case $facts['os']['name'] {
        'Darwin': {

            # Matches both multiuser and multiuser-static
            if $generic_worker_engine =~ /^multiuser/ {
                $owner        = 'root'
                $group        = 'wheel'
                $launch_plist = '/Library/LaunchDaemons/org.mozilla.worker-runner.plist'
                $stale_launch_plist = "/Users/${task_user}/Library/LaunchAgents/org.mozilla.worker-runner.plist"
                # The multiuser engine refuses to start unless every directory
                # above its signing key is root-owned and not group/other writable.
                $data_dir_mode = '0755'
            } else {
                $owner        = $task_user
                $group        = 'staff'
                $launch_plist = "/Users/${task_user}/Library/LaunchAgents/org.mozilla.worker-runner.plist"
                $stale_launch_plist = '/Library/LaunchDaemons/org.mozilla.worker-runner.plist'
                $data_dir_mode = undef
            }

            # Determine architecture
            if /^Apple.*/ in $facts['processors']['models'] {
                $arch_name = 'arm64'
            } else {
                $arch_name = 'amd64'
            }

            # Taskcluster binaries to install
            # Key: installed filename, Value: GitHub release asset name (undef = same as key)
            # Note: generic-worker-simple was renamed to generic-worker-insecure in v62.0.0
            $gw_simple_asset = versioncmp($taskcluster_version, '62.0.0') >= 0 ? {
                true  => 'generic-worker-insecure',
                false => undef,
            }
            $taskcluster_binaries = {
                'start-worker'             => undef,
                'generic-worker-multiuser' => undef,
                'generic-worker-simple'    => $gw_simple_asset,
                'livelog'                  => undef,
                'taskcluster-proxy'        => undef,
            }

            # A typo in a role's signed-binaries map would otherwise be silently
            # ignored and leave that role on ad-hoc binaries, which is exactly
            # the failure this opt-in exists to avoid. Fail the catalog instead.
            $unknown_signed = $signed_binaries.keys - $taskcluster_binaries.keys
            unless empty($unknown_signed) {
                fail("[${module_name}] signed_binaries names no such taskcluster binary: ${unknown_signed.join(', ')}")
            }
            # Likewise for ad-hoc signing: a typo would leave the binary without
            # a cdhash, so its TCC grants would be silently skipped.
            $unknown_adhoc = $adhoc_sign_binaries - $taskcluster_binaries.keys
            unless empty($unknown_adhoc) {
                fail("[${module_name}] adhoc_sign_binaries names no such taskcluster binary: ${unknown_adhoc.join(', ')}")
            }

            # The purge targets one specific user's cache dir, so it only means
            # something where that user persists across tasks: the simple engine
            # (script and task are both ${task_user}) and multiuser-static (static
            # ${task_user}, resolved via sudo). The plain multiuser engine builds a
            # fresh task user per task, so its cache dir is new every time and there
            # is nothing stale to clear. Opting in there would silently do nothing,
            # which is the failure mode #1329 shipped with and that the hiera
            # comments here and in profiles::worker exist to prevent -- so say so
            # instead of quietly rendering a no-op.
            if $purge_metal_shader_cache and $generic_worker_engine == 'multiuser' {
                fail("[${module_name}] purge_metal_shader_cache needs a task user that persists across tasks; the multiuser engine creates a new one per task, so its Metal cache is already empty")
            }
            if $purge_firefox_app_support and $generic_worker_engine == 'multiuser' {
                fail("[${module_name}] purge_firefox_app_support needs a task user that persists across tasks; the multiuser engine creates a new one per task, so its Application Support is already empty")
            }

            # Install binaries directly from GitHub releases, except any the role
            # has opted into Developer-ID-signed builds for.
            $taskcluster_binaries.each |String $bin, $asset_name| {
                $signed_sha256 = $signed_binaries[$bin]
                packages::macos_taskcluster_binary { $bin:
                    version          => $taskcluster_version,
                    arch             => $arch_name,
                    file_destination => "/usr/local/bin/${bin}",
                    asset_name       => $asset_name,
                    repo             => $taskcluster_repo,
                    asset_suffix     => $taskcluster_asset_suffix,
                    adhoc_sign       => $bin in $adhoc_sign_binaries,
                    signed           => $bin in $signed_binaries,
                    # optionally add checksum lookups for the unsigned assets here:
                    # sha256 => lookup("taskcluster::sha256::${bin}-${arch_name}", undef, undef),
                    sha256           => $signed_sha256,
                }
            }

            # Purge generic-worker's persisted cache-state on a version change.
            # Across some version boundaries the on-disk cache-state schema
            # changes (e.g. the ownerUsername/mounterUID fields dropped in
            # v100.5.0), and the new binary aborts at Mounts/Caches init with
            # `json: unknown field ...` when it loads state written by the old
            # binary. These workers reboot themselves between tasks, so there is
            # no reliable manual window to clear this after a bump -- it must
            # land in the same catalog that swaps the binary, before the worker
            # next starts. Fires only when a binary actually changes, or the
            # launchd plist does (an engine switch, which moves the cache-state
            # files from ${data_dir} to ${gw_root_dir}). rm is idempotent and
            # engine-agnostic. The cache dirs this orphans are removed by the
            # unreferenced-cache sweep in worker-runner.sh on the next start.
            exec { 'purge-stale-gw-cache-state-on-version-change':
                command     => "/bin/rm -f ${gw_root_dir}/file-caches.json ${gw_root_dir}/directory-caches.json ${data_dir}/file-caches.json ${data_dir}/directory-caches.json",
                refreshonly => true,
                subscribe   => [
                    File['/usr/local/bin/generic-worker-multiuser'],
                    File['/usr/local/bin/generic-worker-simple'],
                    File[$launch_plist],
                ],
            }

            # Plain multiuser (the builders) pins one task user for the host's life:
            # with numberOfTasksToRun 1, generic-worker reuses next-task-user.json
            # forever and never creates another user (bug 1952130). generic-worker
            # >= ~101 runs tasks through a launch agent that it installs only when
            # it creates a user, so a user made by an older version has none and
            # the worker waits for it until it times out, every boot. Drop the
            # pinned user when the binary changes: generic-worker then creates a
            # new one with its launch agent, sets autologin and exits for the
            # reboot, and its purge of old task users deletes the previous one.
            # Not on multiuser-static, whose next-task-user.json is managed below.
            if $generic_worker_engine == 'multiuser' {
                exec { 'reset-pinned-task-user-on-version-change':
                    command     => "/bin/rm -f ${data_dir}/next-task-user.json ${data_dir}/current-task-user.json",
                    refreshonly => true,
                    subscribe   => File['/usr/local/bin/generic-worker-multiuser'],
                }

                # generic-worker sets autologin for the pinned user but leaves
                # autoLoginUserScreenLocked alone. At 1 macOS locks the screen right
                # after the autologin and every task runs behind the lock screen
                # (found on r8-202). multiuser-static gets the same 0 from
                # macos_utils::autologin_user.
                exec { 'multiuser-autologin-screen-unlocked':
                    command => '/usr/bin/defaults write /Library/Preferences/com.apple.loginwindow autoLoginUserScreenLocked -int 0',
                    unless  => '/bin/test "$(/usr/bin/defaults read /Library/Preferences/com.apple.loginwindow autoLoginUserScreenLocked 2>/dev/null)" = 0',
                }
            }

            # Create worker data dir. For multiuser, it and /opt hold the
            # signing key path, so pin them to root-owned 0755.
            if $generic_worker_engine =~ /^multiuser/ {
                file { '/opt':
                    ensure => 'directory',
                    mode   => '0755',
                    owner  => 'root',
                    group  => 'wheel',
                }
            }
            file { $data_dir:
                ensure => 'directory',
                mode   => $data_dir_mode,
                owner  => $owner,
                group  => $group,
            }

            # Create task dir (requires 0777 permisisons for some chmod commands)
            file { $task_dir:
                ensure => 'directory',
                mode   => '0777',
                owner  => $owner,
                group  => $group,
            }

            # Create tasks, caches, downloads and log dirs
            file { [ $cache_dir, $downloads_dir, $log_dir ]:
                ensure => 'directory',
                mode   => '0700',
                owner  => $owner,
                group  => $group,
            }

            # Generate an ed25519 key. -s, not -f: some hosts have a zero-byte key
            # that the simple engine ignored but multiuser exits 69 on.
            $gw_binary = regsubst($generic_worker_engine, '-static$', '')
            exec { 'create ed25519 signing key':
                cwd     => $data_dir,
                command => "/usr/local/bin/generic-worker-${gw_binary} new-ed25519-keypair --file ${ed25519_signing_key}",
                unless  => "/bin/test -s ${ed25519_signing_key}",
            }

            # Set permissions on ed25519 key
            file { $ed25519_signing_key:
                mode      => '0600',
                show_diff => false,
                owner     => $owner,
                group     => $group,
                require   => Exec['create ed25519 signing key'],
            }

            # The multiuser engine refuses to start if an ACL allow entry on the
            # key or a directory above it grants access. Puppet's file resource
            # doesn't manage macOS ACLs; fail here rather than strip an ACL that
            # something else added on purpose.
            if $generic_worker_engine =~ /^multiuser/ {
                $acl_paths = "/ /opt ${data_dir} ${ed25519_signing_key}"
                exec { 'check no ACLs on signing key path':
                    provider => 'shell',
                    command  => "echo 'ACL allow entry on the signing key path; see ls -lde ${acl_paths}' >&2; exit 1",
                    unless   => "! /bin/ls -lde ${acl_paths} | /usr/bin/grep -Eq '^ *[0-9]+: .* allow '",
                    require  => [File['/opt', $data_dir, $ed25519_signing_key]],
                }
            }

            # TODO: Don't assume worker config variables.  Do better at validating and inject them as needed into the worker config
            # Worker runner config
            file { $worker_runner_conf:
                ensure  => file,
                content => template("${module_name}/worker_runner_config.yaml.erb"),
                mode    => '0600',
                owner   => $owner,
                group   => $group,
            }

            # Worker runner launchd plist
            # This launchd plist works for both multiuser (LaunchDaemon) and simple (LaunchAgent)
            file { $launch_plist:
                ensure  => present,
                content => template("${module_name}/org.mozilla.worker-runner.plist.erb"),
                mode    => '0644',
                owner   => $owner,
                group   => $group,
            }

            # Remove the plist for the other engine, so a host that switches between
            # simple and multiuser* doesn't start a second worker-runner.
            file { $stale_launch_plist:
                ensure => absent,
            }

            # Generic Worker multiuser-static requirements
            # for taskcluster versions v86.0.0 and greater
            if $generic_worker_engine == 'multiuser-static' and versioncmp($taskcluster_version, '86.0.0') >= 0 {
                # LaunchAgent to execute tasks with desktop access
                # Generic Worker creates this file automatically but
                # not if running in this static user mode, so we
                # manually create it here
                file { "/Users/${task_user}/Library/LaunchAgents/com.mozilla.genericworker.launchagent.plist":
                    ensure  => present,
                    content => template("${module_name}/com.mozilla.genericworker.launchagent.plist.erb"),
                    mode    => '0644',
                    owner   => $task_user,
                    group   => 'staff',
                }

                # Create next-task-user.json file to run all tasks as static user
                file { "${gw_root_dir}/next-task-user.json":
                    ensure  => file,
                    content => template("${module_name}/next-task-user.json.erb"),
                    mode    => '0600',
                    owner   => 'root',
                    group   => 'wheel',
                }
            }

            # Worker runner wrapper script
            file { '/usr/local/bin/worker-runner.sh':
                ensure  => present,
                content => template("${module_name}/worker-runner.sh.erb"),
                mode    => '0755',
            }

            # Opt-in per role; absent entirely where $reclaim_free_space_gb is
            # undef, so roles that do not need it gain no resource at all. Runs as
            # root via a NOPASSWD sudoers rule (see
            # roles_profiles::profiles::cltbld_user), so it must not be writable
            # by the task user that can invoke it.
            if $reclaim_free_space_gb {
                file { '/usr/local/bin/reclaim_worker_caches.sh':
                    ensure => present,
                    source => "puppet:///modules/${module_name}/reclaim_worker_caches.sh",
                    owner  => 'root',
                    group  => 'wheel',
                    mode   => '0755',
                }
            }

            # Add taskcluster host entry
            host { 'taskcluster':
                ip => '127.0.0.1'
            }

            httpd::config { 'proxy.conf':
                content => template("${module_name}/proxy-httpd.conf.erb"),
            }
        }
        default: {
            fail("${module_name} is not supported on ${facts['os']['release']}")
        }
    }

}
