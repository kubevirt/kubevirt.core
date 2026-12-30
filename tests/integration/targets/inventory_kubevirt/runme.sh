#!/usr/bin/env bash
set -eux

export ANSIBLE_CALLBACKS_ENABLED=ansible.posix.profile_tasks
export ANSIBLE_INVENTORY_ENABLED=kubevirt.core.kubevirt

if [ -f "extra_vars.sh" ]; then
    source extra_vars.sh
fi

NAMESPACE="test-inventory-kubevirt-$(tr -dc '[:lower:]' < /dev/urandom | head -c 5)"
SECONDARY_NETWORK=${SECONDARY_NETWORK:-default/kindexgw}

cleanup() {
    ansible localhost -m kubernetes.core.k8s -a "name=${NAMESPACE} api_version=v1 kind=Namespace state=absent"
    rm -rf all.yml all.yml.new cache_after.yml cache_before.yml cleanup.yml empty.yml label.yml net.yml playbook.yml \
           test.cache.kubevirt.yml test.kubevirt.yml test.label.kubevirt.yml test.net.kubevirt.yml verify.yml \
           kubevirt-cache
}
trap cleanup EXIT

# Prepare the test environment
ansible localhost -m kubernetes.core.k8s -a "name=${NAMESPACE} api_version=v1 kind=Namespace state=present"
ansible-playbook \
  -e "NAMESPACE=${NAMESPACE}" \
  -e "SECONDARY_NETWORK=${SECONDARY_NETWORK}" \
  generate.yml

# Run the tests
ansible-inventory -i test.kubevirt.yml -y --list --output empty.yml "$@"

ansible-playbook playbook.yml "$@"

# Wait for the inventory to stabilize: kubevirt_vm's wait does not cover
# guest-agent IP reporting, so VMI status may keep changing for a while.
ansible-inventory -i test.kubevirt.yml -y --list --output all.yml "$@"
stabilized=0
for _ in $(seq 1 30); do
    ansible-inventory -i test.kubevirt.yml -y --list --output all.yml.new "$@"
    if cmp --silent all.yml all.yml.new; then
        stabilized=1
        break
    fi
    mv all.yml.new all.yml
    sleep 5
done
if [ "${stabilized}" -ne 1 ]; then
    echo "WARNING: inventory did not stabilize after 30 tries; continuing with the latest snapshot" >&2
fi
rm -f all.yml.new

ansible-inventory -i test.cache.kubevirt.yml -y --list --output cache_before.yml "$@"
ansible-inventory -i test.label.kubevirt.yml -y --list --output label.yml "$@"
ansible-inventory -i test.net.kubevirt.yml -y --list --output net.yml "$@"

ansible-playbook cleanup.yml "$@"

ansible-inventory -i test.cache.kubevirt.yml -y --list --output cache_after.yml "$@"

ansible-playbook verify.yml "$@"
