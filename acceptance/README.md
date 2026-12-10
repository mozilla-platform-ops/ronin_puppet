# Beaker acceptance tests

Start with `bitbar_devicepool` on a disposable Ubuntu 22.04 VM. Install Multipass, the repository Ruby version and Bundler, then run:

```sh
(cd acceptance && bundle install)
./bin/beaker-bitbar
```

The command applies **committed** manifests and Hiera data, checks systemd, accounts, Python and packages with Beaker, and deletes the guest on exit. No Vault or cloud credentials are required. On Linux the Multipass QEMU driver needs KVM.

This is the first migration target. Keep the matching Kitchen job as a comparison until both implementations have passed on the same revision. The remaining Linux suites (including shared netperf checks and Wayland inputs), native macOS Serverspec suites, and Azure Windows Pester suites still run unchanged. Keep Pester for the Windows migration; compare discovered/skipped tests and verify failure propagation and JUnit collection before switching required checks.
