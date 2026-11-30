# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Compile .NET native images after all other resources, so the images include
# the assemblies that the image build installed.
class roles_profiles::profiles::dotnet_native_images {
  stage { 'dotnet_native_images':
    require => Stage['main'],
  }
  class { 'win_os_settings::dotnet_native_images':
    stage => 'dotnet_native_images',
  }
}
