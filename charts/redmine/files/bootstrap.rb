# Evaluated only by the hooks after migrations. JSON contains no passwords.
require 'json'
spec = JSON.parse(ENV.fetch('BOOTSTRAP_SPEC'))
fresh_only = spec.fetch('mode') == 'bootstrap'

def write_setting(key, value, fresh_only)
  raise "Unknown setting #{key}" unless Setting.available_settings.key?(key)
  record = Setting.find_or_initialize_by(name: key)
  return if record.persisted? && fresh_only
  if key.start_with?('plugin_')
    value = (Setting[key] || {}).deep_stringify_keys.deep_merge(value)
  end
  return if record.persisted? && record.value == value
  record.value = value
  record.save!
end

ActiveRecord::Base.transaction do
  if spec['initializeAdmin'] && !User.default_admin_account_changed?
    password = ENV.fetch('ADMIN_PASSWORD')
    raise 'A strong initial admin password (16+ characters) is required' if password.size < 16
    user = User.active.find_by!(login: 'admin')
    user.password = password
    user.password_confirmation = password
    user.must_change_passwd = false
    user.save!
  end
  spec.fetch('settings').each do |key, value|
    raise 'Use pluginSettings for plugin configuration' if key.start_with?('plugin_')
    write_setting(key, value, fresh_only)
  end
  plugins = spec.fetch('pluginSettings').deep_merge(JSON.parse(ENV.fetch('PLUGIN_SECRETS', '{}')))
  if (oidc = spec['oidc'])
    plugins['redmine_oidc'] = {
      'issuer_url' => oidc.fetch('issuer'), 'client_identifier' => oidc.fetch('clientID'),
      'client_secret' => ENV.fetch('OIDC_SECRET'), 'button_label' => oidc.fetch('label'),
      'scopes' => 'openid email profile', 'email_matching' => '0',
      'auto_registration' => '0', 'oidc_primary_login' => '0', 'oidc_auto_login' => '0'
    }
  end
  plugins.each do |id, settings|
    raise "Missing plugin #{id}" unless Redmine::Plugin.installed?(id.to_sym)
    write_setting("plugin_#{id}", settings, fresh_only)
  end
  if (ldap = spec['ldap'])
    src = AuthSourceLdap.find_or_initialize_by(name: ldap.fetch('name'))
    unless fresh_only && src.persisted?
      src.assign_attributes(host: ldap.fetch('host'), port: ldap.fetch('port'),
                            base_dn: ldap.fetch('baseDN'), tls: true, verify_peer: true,
                            attr_login: ldap.fetch('loginAttribute'), attr_mail: ldap.fetch('mailAttribute'),
                            attr_firstname: ldap.fetch('firstNameAttribute'),
                            attr_lastname: ldap.fetch('lastNameAttribute'),
                            onthefly_register: ldap.fetch('onTheFly'), account: ENV.fetch('LDAP_BIND_DN'))
      password = ENV.fetch('LDAP_PASSWORD')
      src.account_password = password unless src.account_password == password
      src.save! if src.new_record? || src.changed?
    end
  end
end
puts 'Redmine settings applied'
