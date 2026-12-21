require 'yaml'

abort 'Usage: verify_ios_release_dependencies.rb SOURCE_YAML SOURCE_LOCK RELEASE_YAML RELEASE_LOCK' unless ARGV.length == 4
source, source_lock, release, release_lock = ARGV.map { |path| YAML.safe_load(File.read(path)) }

removed = source.fetch('dev_dependencies').delete('integration_test')
abort 'Expected the Flutter SDK integration_test dev dependency' unless removed == {'sdk' => 'flutter'}
abort 'Unexpected release manifest change' unless release == source

before = source_lock.fetch('packages')
after = release_lock.fetch('packages')
abort 'integration_test is still resolved' if after.key?('integration_test')
abort 'Source lockfile lacks integration_test' unless before.key?('integration_test')
abort 'SDK constraints changed' unless source_lock.fetch('sdks') == release_lock.fetch('sdks')
after.each do |name, entry|
  abort "Unexpected dependency change: #{name}" unless before[name] == entry
end
before.each do |name, entry|
  next unless entry.fetch('dependency') == 'direct main'
  abort "Missing runtime dependency: #{name}" unless after.key?(name)
end
puts "BT_IOS_RELEASE_DEPS_PASS: #{after.length} locked packages retained; #{before.length - after.length} removed"
