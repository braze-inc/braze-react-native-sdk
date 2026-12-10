# React Native 0.87 and 0.88 build static pods that use Swift packages into the shared products directory.
# They then rewrite the aggregate module map references and assume the module name equals the pod name.
# This pod is named "braze-react-native-sdk" and its module is "braze_react_native_sdk", so the path is not rewritten.
# This file extends the rewrite to cover that path. It does nothing on other React Native versions.
#
# React Native versions before 0.87 also create the Swift package objects with generated IDs that can match IDs
# already in the Pods project, such as the project root object. That overwrites the existing object and Xcode then
# reports the Pods project as damaged. This file makes those IDs unique where React Native does not.
module BrazeReactNativeSDKSPM
  POD_NAME = 'braze-react-native-sdk'.freeze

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
