require 'json'

package = JSON.parse(File.read(File.join(__dir__, 'package.json')))
# Package.swift is the single source of truth for the Braze Swift SDK version.
braze_swift_version = File.read(File.join(__dir__, 'Package.swift'))[/let brazeSwiftSDKVersion = "([^"]+)"/, 1]
raise 'Could not read brazeSwiftSDKVersion from Package.swift' unless braze_swift_version

# React Native 0.82 is the first version that always runs the New Architecture, which is the only
# architecture this SDK supports. Fail the install early on anything older.
min_react_native_version = Gem::Version.new('0.82.0')
react_native_version = begin
  root = Pod::Config.instance.installation_root.to_s
  rn_package = ENV['REACT_NATIVE_PATH'] && File.expand_path(File.join(ENV['REACT_NATIVE_PATH'], 'package.json'), root)
  unless rn_package && File.exist?(rn_package)
    rn_package = Dir.chdir(root) { `node --print "require.resolve('react-native/package.json')" 2>/dev/null`.strip }
  end
  JSON.parse(File.read(rn_package))['version'] if File.exist?(rn_package.to_s)
rescue StandardError
  # The version can't be resolved outside of an app (e.g. when linting the podspec).
  nil
end

react_native_release = react_native_version && Gem::Version.new(react_native_version.split('-').first)
# Nightly builds are versioned `0.0.0-<date>-<sha>`.
is_unsupported_react_native = react_native_release &&
  react_native_release != Gem::Version.new('0.0.0') &&
  react_native_release < min_react_native_version

# `install_modules_dependencies` and `spm_dependency` are React Native CocoaPods helpers (react_native_pods.rb).
has_react_native_helpers = respond_to?(:install_modules_dependencies, true) && respond_to?(:spm_dependency, true)

if is_unsupported_react_native || !has_react_native_helpers
  # CocoaPods appends its own period to the message.
  minimum_version_label = min_react_native_version.segments.first(2).join('.')
  raise "@braze/react-native-sdk requires React Native #{minimum_version_label} or later " \
    "(found #{react_native_version || 'an unknown version'}). " \
    "See https://reactnative.dev/docs/upgrading to upgrade"
end

Pod::Spec.new do |s|
  s.name           = 'braze-react-native-sdk'
  s.version        = package['version']
  s.summary        = package['description']
  s.description    = package['description']
  s.license        = package['license']
  s.author         = package['author']
  s.homepage       = package['homepage']
  s.source         = { :git => 'git+https://github.com/braze-inc/braze-react-native-sdk.git', :tag => s.version }

  s.requires_arc   = true
  s.platform       = :ios, '15.1'

  s.static_framework = true

  s.preserve_paths = 'LICENSE.md', 'README.md', 'package.json', 'index.js', 'braze_spm.rb', 'Package.swift'
  s.source_files   = 'iOS/**/*.{h,m,mm,swift}'
  s.private_header_files = 'iOS/BrazeReactBridge/BrazeReactBridge/BrazeBannerView.h',
                           'iOS/BrazeReactBridge/BrazeReactBridge/BrazeReactSwiftInterface.h'

  # The Braze Swift SDK is imported into CocoaPods through Swift Package Manager with a React Native-provided helper.
  require_relative 'braze_spm'
  spm_dependency(s,
    url: 'https://github.com/braze-inc/braze-swift-sdk',
    requirement: { kind: 'upToNextMinorVersion', minimumVersion: braze_swift_version },
    products: ['BrazeKit', 'BrazeLocation', 'BrazeUI']
  )

  # Swift/Objective-C compatibility
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES'
  }

  install_modules_dependencies(s)
end
