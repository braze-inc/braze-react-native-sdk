# React Native 0.87 and 0.88 build static pods that use Swift packages into the shared products directory.
# They then rewrite the aggregate module map references and assume the module name equals the pod name.
# This pod is named "braze-react-native-sdk" and its module is "braze_react_native_sdk", so the path is not rewritten.
# This file extends the rewrite to cover that path. It does nothing on other React Native versions.
#
# React Native versions before 0.87 also create the Swift package objects with generated IDs that can match IDs
# already in the Pods project, such as the project root object. That overwrites the existing object and Xcode then
# reports the Pods project as damaged. This file makes those IDs unique where React Native does not.
#
# When this pod has its own build directory, such as with `use_frameworks!`, Xcode writes the signature files of
# the BrazeKit and BrazeLocation xcframeworks to both that directory and the app's. Archiving copies them all to
# the "Signatures" directory of the archive and fails on the second copy, because the file already exists. This
# file adds a build phase to the app that removes the app's copy.
module BrazeReactNativeSDKSPM
  POD_NAME = 'braze-react-native-sdk'.freeze
  SIGNATURE_PHASE_NAME = '[Braze] Remove duplicate xcframework signature files'.freeze

  # Only removes the files that the pod's build directory also has. Without that directory, the pod is built
  # into the app's build directory, which then has the only copy.
  def self.signature_phase_script(pod)
    <<~SCRIPT
      for signature in "${PODS_CONFIGURATION_BUILD_DIR}/#{pod.label}/"*.signature; do
        if [ -f "$signature" ]; then
          rm -f "${CONFIGURATION_BUILD_DIR}/$(basename "$signature")"
        fi
      done
    SCRIPT
  end

  def self.add_signature_phase(target, script)
    phase = target.shell_script_build_phases.find { |candidate| candidate.name == SIGNATURE_PHASE_NAME }
    return false if phase && phase.shell_script == script

    phase ||= target.new_shell_script_build_phase(SIGNATURE_PHASE_NAME)
    phase.shell_script = script
    # The phase has no outputs to declare. This stops Xcode from warning that it runs on every build.
    phase.always_out_of_date = '1' if phase.respond_to?(:always_out_of_date=)
    true
  end

  module SPMManagerSignatures
    def apply_on_post_install(installer)
      super

      installer.aggregate_targets.each do |aggregate_target|
        pod = aggregate_target.pod_targets.find { |candidate| candidate.pod_name == BrazeReactNativeSDKSPM::POD_NAME }
        next unless pod

        script = BrazeReactNativeSDKSPM.signature_phase_script(pod)
        apps = aggregate_target.user_targets.select { |target| target.symbol_type == :application }
        changed = apps.map { |app| BrazeReactNativeSDKSPM.add_signature_phase(app, script) }.any?
        aggregate_target.user_project.save if changed
      end
    end
  end

  module UniqueUUIDs
    def generate_uuid
      uuid = super
      uuid = super while objects_by_uuid.key?(uuid)
      uuid
    end
  end

  module SPMManagerUniqueUUIDs
    private

    def add_spm_to_target(project, target, url, requirement, products)
      project.extend(BrazeReactNativeSDKSPM::UniqueUUIDs) unless project.is_a?(BrazeReactNativeSDKSPM::UniqueUUIDs)
      super
    end
  end

  module SPMManager
    private

    def rewrite_aggregate_modulemap_references(installer, pod_names)
      super

      moved_pods = installer.pod_targets.select do |pod|
        pod.pod_name == BrazeReactNativeSDKSPM::POD_NAME &&
          pod_names.include?(pod.label) &&
          pod.label != pod.product_module_name
      end
      return if moved_pods.empty?

      installer.aggregate_targets.each do |aggregate_target|
        aggregate_target.xcconfigs.each do |config_name, config_file|
          changed = false
          %w[OTHER_CFLAGS OTHER_SWIFT_FLAGS].each do |key|
            value = config_file.attributes[key]
            next unless value

            updated_value = moved_pods.reduce(value) do |acc, pod|
              acc.gsub(
                "${PODS_CONFIGURATION_BUILD_DIR}/#{pod.label}/#{pod.product_module_name}.modulemap",
                "${PODS_CONFIGURATION_BUILD_DIR}/#{pod.product_module_name}.modulemap"
              )
            end
            next if updated_value == value

            config_file.attributes[key] = updated_value
            changed = true
          end
          config_file.save_as(aggregate_target.xcconfig_path(config_name)) if changed
        end
      end
    end
  end
end

if defined?(::SPMManager) &&
   ::SPMManager.private_method_defined?(:rewrite_aggregate_modulemap_references) &&
   !::SPMManager.ancestors.include?(BrazeReactNativeSDKSPM::SPMManager)
  ::SPMManager.prepend(BrazeReactNativeSDKSPM::SPMManager)
end

if defined?(::SPMManager) &&
   ::SPMManager.private_method_defined?(:add_spm_to_target) &&
   !::SPMManager.private_method_defined?(:new_object) &&
   !::SPMManager.ancestors.include?(BrazeReactNativeSDKSPM::SPMManagerUniqueUUIDs)
  ::SPMManager.prepend(BrazeReactNativeSDKSPM::SPMManagerUniqueUUIDs)
end

if defined?(::SPMManager) &&
   ::SPMManager.method_defined?(:apply_on_post_install) &&
   !::SPMManager.ancestors.include?(BrazeReactNativeSDKSPM::SPMManagerSignatures)
  ::SPMManager.prepend(BrazeReactNativeSDKSPM::SPMManagerSignatures)
end
