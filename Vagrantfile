# frozen_string_literal: true
require "json"

# DO2 LinuxNetwork reproducible VirtualBox lab.
# Management NIC (adapter 1) is kept for Vagrant SSH/provisioning.
# Lab NICs are isolated VirtualBox Internal Networks. The provisioning
# script assigns the addresses used by the eight lab parts automatically.

Vagrant.configure("2") do |config|
  lab_config_path = File.join(__dir__, "lab.config.json")
  lab_config = JSON.parse(File.read(lab_config_path, encoding: "UTF-8"))
  lab_user = lab_config.fetch("username").to_s
  lab_password = lab_config.fetch("password").to_s
  management_user = lab_config.fetch("management_username", "vagrant").to_s
  management_password = lab_config.fetch("management_password", "vagrant").to_s
  raise "lab.config.json: username must not be empty" if lab_user.empty?
  raise "lab.config.json: password must not be empty" if lab_password.empty?

  # Canonical stopped publishing Vagrant boxes starting with Ubuntu 24.04.
  # Bento provides the Ubuntu 24.04 VirtualBox box used by this lab.
  config.vm.box = ENV.fetch("LAB_BOX", "bento/ubuntu-24.04")
  config.vm.box_url = ENV.fetch(
    "LAB_BOX_URL",
    "https://vagrantcloud.com/bento/boxes/ubuntu-24.04/versions/202510.26.0/providers/virtualbox/amd64/vagrant.box"
  )
  # Vagrant uses the separate management account while provisioning. The
  # selected lab account is created/updated by bootstrap.sh.
  config.ssh.username = management_user
  config.ssh.password = management_password
  config.ssh.insert_key = false
  config.vm.synced_folder ".", "/vagrant", disabled: true

  machines = {
    "ws1"  => { group: "basic",    nics: ["do2-basic"] },
    "ws2"  => { group: "basic",    nics: ["do2-basic"] },
    "ws11" => { group: "advanced", nics: ["do2-ws11-r1"] },
    "r1"   => { group: "advanced", nics: ["do2-ws11-r1", "do2-r1-r2"] },
    "r2"   => { group: "advanced", nics: ["do2-r1-r2", "do2-r2-lan"] },
    "ws21" => { group: "advanced", nics: ["do2-r2-lan"] },
    "ws22" => { group: "advanced", nics: ["do2-r2-lan"] }
  }

  # Fixed ports make password-only SSH from WSL deterministic.
  ssh_ports = {
    "ws1" => 2201,
    "ws2" => 2202,
    "ws11" => 2203,
    "r1" => 2204,
    "r2" => 2205,
    "ws21" => 2206,
    "ws22" => 2207
  }

  machines.each do |name, spec|
    config.vm.define name do |node|
      node.vm.hostname = name
      node.vm.network "forwarded_port",
                      guest: 22,
                      host: ssh_ports.fetch(name),
                      id: "ssh",
                      auto_correct: false

      node.vm.provider "virtualbox" do |vb|
        vb.name = "do2-#{name}"
        vb.memory = ENV.fetch("LAB_RAM_MB", "768").to_i
        vb.cpus = ENV.fetch("LAB_CPUS", "1").to_i
        vb.gui = ENV.fetch("LAB_GUI", "0") == "1"

        spec[:nics].each_with_index do |network_name, idx|
          adapter = idx + 2
          vb.customize ["modifyvm", :id,
                        "--nic#{adapter}", "intnet",
                        "--intnet#{adapter}", network_name,
                        "--nictype#{adapter}", "82540EM",
                        "--cableconnected#{adapter}", "on"]

          # Stable MAC addresses make the DHCP part reproducible and let the
          # ws11 reservation match the value required by the assignment.
          fixed_macs = {
            "ws11" => "1010101010BA",
            "ws21" => "101010101021",
            "ws22" => "101010101022"
          }
          if adapter == 2 && fixed_macs.key?(name)
            vb.customize ["modifyvm", :id, "--macaddress#{adapter}", fixed_macs.fetch(name)]
          end
        end
      end

      node.vm.provision "shell",
                         path: "scripts/bootstrap.sh",
                         privileged: true,
                         env: {
                           "DO2_LAB_USER" => lab_user,
                           "DO2_LAB_PASSWORD" => lab_password,
                           "DO2_BOOTSTRAP_USER" => management_user,
                           "DO2_BOOTSTRAP_PASSWORD" => management_password
                         }
    end
  end
end
