# Keep the original application directory and the stock Bundler installation.
require 'json'
require 'fileutils'
spec = JSON.parse(ENV.fetch('PREPARE_SPEC'))
root = '/work'
File.write("#{root}/database.yml", ENV.fetch('DATABASE_TEMPLATE'))
if ENV['SMTP_TEMPLATE']
  File.write("#{root}/configuration.yml", ENV.fetch('SMTP_TEMPLATE'))
end
if spec['customCA']
  File.write("#{root}/ca.pem", File.read('/etc/ssl/certs/ca-certificates.crt') + "\n" + File.read('/cert/ca.crt'))
end
unless spec.fetch('gems').empty?
  gems = spec['gems'].map do |gem|
    "gem #{gem.fetch('name').dump}, #{gem.fetch('version').dump}"
  end
  File.write("#{root}/Gemfile.local", gems.join("\n") + "\n")
end
if spec['lock']
  FileUtils.cp('/lock/Gemfile.lock', "#{root}/Gemfile.lock")
  File.chmod(0644, "#{root}/Gemfile.lock")
end
unless spec.fetch('mirror').empty?
  require 'yaml'
  path = File.join(ENV.fetch('BUNDLE_APP_CONFIG', '.bundle'), 'config')
  config = File.exist?(path) ? YAML.safe_load_file(path) : {}
  config['BUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/'] = spec['mirror']
  File.write("#{root}/bundler-config", config.to_yaml)
end
