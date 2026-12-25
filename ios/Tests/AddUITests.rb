# Add an isolated test bundle to the disposable CI checkout. The production
# Xcode project and publisher ZIP contain no automation or recording code.
require 'xcodeproj'
project = Xcodeproj::Project.open('ElementsCustomer.xcodeproj')
app = project.targets.find { |t| t.name == 'ElementsCustomer' }
test = project.new_target(:ui_test_bundle, 'Walkthrough', :ios, '17.0')
test.add_dependency(app)
test.add_file_references([project.main_group.new_file('Tests/Walkthrough.swift')])
test.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.shiptavio.elements.uitests',
    'PRODUCT_NAME' => 'Walkthrough',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'SWIFT_VERSION' => '5.0', 'TEST_TARGET_NAME' => app.name,
    'TARGETED_DEVICE_FAMILY' => '1', 'IPHONEOS_DEPLOYMENT_TARGET' => '17.0'
  )
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.configure_with_targets(app, test)
scheme.save_as(project.path, 'CaptureElements', true)
