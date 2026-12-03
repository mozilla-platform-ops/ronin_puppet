# == Define: windows::environment
#
# Set Windows environment variable to the given value.
#
# === Parameters
#
# [*value*]
#  The value that the environment variable should be, required by default
#  (when ensure = 'present').
#
# [*ensure*]
#  The ensure value for the resource, must be 'present' or 'absent'.
#  Defaults to 'present'.  When set to 'absent', the environment variable
#  is removed.
#
# [*variable*]
#  The environment variable to set, defaults to the name of the resource.
#
# [*target*]
#  The location where an environment variable is stored, must be either
#  'Machine' (the default) or 'User'.
#
define windows::environment(
  $value                    = undef,
  $ensure                   = 'present',
  $variable                 = $name,
  Enum['Machine', 'User'] $target = 'Machine',
) {

  if ! ($ensure in ['present', 'absent']) {
    fail("Invalid windows::environment ensure value.\n")
  }
  if $ensure == 'present' and ! $value {
    fail("Must provide a value to set ${variable} with.\n")
  }

  include windows::refresh_environment

  if $target == 'Machine' {
    # A registry check takes milliseconds. The exec below starts PowerShell
    # twice, about 1.2 s for each variable.
    registry_value { "HKLM\\SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Environment\\${variable}":
      ensure => $ensure,
      type   => string,
      data   => $value,
      notify => Class['windows::refresh_environment'],
    }
  } else {
    if $ensure == 'present' {
      $command = "[Environment]::SetEnvironmentVariable(\"${variable}\", \"${value}\", \"${target}\")"
      $unless = "if ([Environment]::GetEnvironmentVariable(\"${variable}\", \"${target}\") -ne \"${value}\"){ exit 1 }"
    } else {
      $command = "[Environment]::SetEnvironmentVariable(\"${variable}\", \$null, \"${target}\")"
      $unless = "if ([Environment]::GetEnvironmentVariable(\"${variable}\", \"${target}\") -ne \$null){ exit 1 }"
    }

    # Execute the command that sets or unsets the environment variable, and
    # refresh the environment.
    exec { "env-${name}-${target}":
      command  => $command,
      unless   => $unless,
      provider => 'powershell',
      notify   => Class['windows::refresh_environment'],
    }
  }
}
