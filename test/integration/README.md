# integration testing

## template for different behaviors on each OS

```ruby
# template

if os.family == 'debian' && os.release.start_with?('18.04')
  #
elsif os.family == 'debian' && os.release.start_with?('22.04')
  #
elsif os.family == 'debian' && os.release.start_with?('24.04')
  #
else
  # shouldn't be here
  # for other OS families or versions, show error
  describe command('false') do
    its(:exit_status) { should eq 0 }
    its(:stdout) { should_not match /NONO/ }
  end
end
```

## Windows

Windows Kitchen uses `kitchen-pester` 1.2.2 and Pester 6.2.0. The tests are in
`windows/pester/`, grouped by Windows resource type: programs, registry,
services, scheduled tasks, files, environment variables, drivers, certificates,
network, storage, and system settings. Each file uses application or feature
contexts. The offline NVIDIA install has a separate behavior test. Role
conditions select checks within these shared files.
Linux and macOS keep their existing verifiers.

Run the Windows suite with the role and pool ID from the Windows CI matrix:

```sh
export KITCHEN_YAML=.kitchen_configs/kitchen.windows.yml
export PUPPET_ROLE=win116425h2azure
export WORKER_POOL_ID=win11-64-25h2
bundle exec kitchen test windows-win11-64-25h2
```

The existing Azure credentials, `KITCHEN_ADMIN_PASSWORD`, and `RONIN_REF` are
also required. The Windows GitHub Actions workflow sets these values.

Tests read the installed Puppet role from the Ronin registry key. If you set
`PUPPET_ROLE`, it must match the installed role. `Get-HieraValue` uses the same
role-specific Hiera keys and fallbacks as the Puppet profiles.

For an existing 24H2 hardware worker (`win116424h2hw*`), use an SSH Kitchen
configuration with a no-op provisioner and the same Pester verifier. Do not use
the Azure provisioner on an existing worker. Use its actual pool ID for
`WORKER_POOL_ID`. The tests use `C:/ronin` on hardware and `C:/ronin_puppet` in
Azure CI. Azure-only assertions are not used on hardware.

The hardware assertions live in the corresponding program, service, scheduled task,
driver, file, and system suites. `Programs.Tests.ps1` checks targeted AppX packages
for existing and new users; `Services.Tests.ps1` checks AppXSvc itself. Ref roles require the Intel Graphics Software service
to be absent. Other hardware roles check for the service when the installer is
staged or required. NUC13 roles also check staged BIOS files and the latest
retained BIOS apply outcome. This does not read or change firmware settings.
Run hardware Pester checks after Puppet, before starting worker-runner. The service
must be installed; no task user needs to be signed in. After startup, verify separately
that this worker claims and completes a Taskcluster smoke task.

Pester 6.2 loads `Pester.BeforeContainer.ps1` automatically for each test file.
It supplies shared settings during discovery and execution. Tests do not need
to import a settings file. `Run.RepoRoot` is set to the verifier directory so
this also works in Kitchen's copied suite, which has no Git checkout.
Use discovery for role selection and test data. Pass discovery data to tests
with `-ForEach`. Inspect the resources under test in `BeforeAll` or `It`.
Give independent checks separate `It` blocks so one failure does not hide another.

The verifier installs Pester on the test VM and runs PowerShell there. It returns
JUnit XML and the generated command script to `test-results/<instance>/`,
including after test failures. The Windows CI job uploads these files as an
artifact. Test failures and discovery errors fail the Kitchen command.

Use PSScriptAnalyzer 1.25.0 to check and format the PowerShell files. The Windows
workflow checks both lint and formatting. From PowerShell at the repository root:

```powershell
$path = 'test/integration/windows/pester'
$settings = "$path/PSScriptAnalyzerSettings.psd1"
Invoke-ScriptAnalyzer -Path $path -Recurse -Settings $settings
Get-ChildItem $path -Recurse -Include *.ps1,*.psd1 | ForEach-Object {
    $formatted = Invoke-Formatter -ScriptDefinition (Get-Content $_.FullName -Raw) -Settings $settings
    [System.IO.File]::WriteAllText($_.FullName, $formatted)
}
```

The layout follows [dbatools' test structure](https://github.com/dataplat/dbatools/tree/development/tests):
separate files, setup in `BeforeAll`, named `Context` blocks where needed, and
short assertions. These tests use Pester 6 assertions. The analyzer checks syntax
for Windows PowerShell 5.1 and PowerShell 7.4. Its settings exclude unused-variable
warnings because Pester setup passes variables between test scopes.
