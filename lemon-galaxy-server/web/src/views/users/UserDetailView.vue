<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { ArrowLeftOutlined, EditOutlined, MoreOutlined } from '@antdv-next/icons'
import * as api from '@/api'
import type { Device, User } from '@/api'
import InfoTip from '@/components/InfoTip.vue'
import PlatformIcon from '@/components/PlatformIcon.vue'
import StatusBadge from '@/components/StatusBadge.vue'
import { t } from '@/locales'
import { crumb } from '@/stores/crumb'
import { toast } from '@/utils/feedback'
import { dateTime, fromNow, initials, num } from '@/utils/format'
import { accountStatusLabel, accountStatusTone, deviceKindLabel } from '@/utils/labels'
import UserActionsHost from './UserActionsHost.vue'
import UserFormModal from './UserFormModal.vue'
import { userMenuItems, userStatusTags, type UserAction } from './userStatus'

const route = useRoute()
const router = useRouter()
const id = Number(route.params.id)

const user = ref<User | null>(null)
const notFound = ref(false)
const devices = ref<Device[]>([])
const devicesTotal = ref(0)
const devicesLoading = ref(false)

async function loadUser() {
  try {
    user.value = await api.getUser(id, true)
    crumb.value = user.value.username
  } catch (e) {
    if (e instanceof api.ApiError && e.status === 404) notFound.value = true
    else toast.error(api.errorText(e))
  }
}

async function loadDevices() {
  devicesLoading.value = true
  try {
    const r = await api.listDevices({ user_id: id, page: 1, page_size: 50 })
    devices.value = r.items
    devicesTotal.value = r.total
  } catch {
    /* 已统一提示 */
  } finally {
    devicesLoading.value = false
  }
}

// ---------- 基本信息 / 操作 ----------

const formOpen = ref(false)
const host = ref<InstanceType<typeof UserActionsHost>>()

function onMore(info: { key: string | number }) {
  if (user.value) host.value?.run(String(info.key) as UserAction, user.value)
}
function onChanged(u: User) {
  user.value = u
  crumb.value = u.username
  loadDevices()
}

const deviceColumns = computed(() => [
  { title: t('devices.colDevice'), key: 'device' },
  { title: t('devices.colKind'), key: 'kind', width: 130 },
  { title: t('devices.binding'), key: 'binding', width: 130 },
  { title: t('devices.colStatus'), key: 'online', width: 160 },
])

function bindingOf(d: Device) {
  return d.accounts.find((a) => a.user_id === id)
}

onMounted(async () => {
  crumb.value = ''
  await loadUser()
  if (!notFound.value) {
    loadDevices()
  }
})
onBeforeUnmount(() => (crumb.value = ''))
</script>

<template>
  <div class="page">
    <a-result v-if="notFound" status="404" :title="t('userDetail.notFound')">
      <template #extra>
        <a-button @click="router.push('/admin/users')">{{ t('common.back') }}</a-button>
      </template>
    </a-result>

    <template v-else>
      <div class="page-head">
        <a-button type="text" class="back" :aria-label="t('common.back')" @click="router.push('/admin/users')"><ArrowLeftOutlined /></a-button>
        <template v-if="user">
          <span class="avatar big" :class="{ off: user.disabled }">{{ initials(user.display_name || user.username) }}</span>
          <div class="title-block">
            <h1>{{ user.display_name || user.username }}</h1>
            <div class="sub mono">{{ user.username }}</div>
          </div>
          <div class="tag-row">
            <StatusBadge v-for="s in userStatusTags(user)" :key="s.text" :tone="s.tone" :text="s.text" />
          </div>
          <span class="spacer" />
          <a-button @click="formOpen = true">
            <template #icon><EditOutlined /></template>
            {{ t('common.edit') }}
          </a-button>
          <a-dropdown :trigger="['click']" placement="bottomRight" :menu="{ items: userMenuItems(user) }" @menu-click="onMore">
            <a-button>
              <template #icon><MoreOutlined /></template>
              {{ t('common.more') }}
            </a-button>
          </a-dropdown>
        </template>
        <a-skeleton v-else active :paragraph="false" :title="{ width: 240 }" />
      </div>

      <section class="panel">
        <div class="panel-head">{{ t('userDetail.basic') }}</div>
        <div class="panel-body">
          <dl v-if="user" class="kv">
            <dt>{{ t('userDetail.username') }}</dt>
            <dd class="mono">{{ user.username }}</dd>
            <dt>{{ t('userDetail.displayName') }}</dt>
            <dd>{{ user.display_name || '—' }}</dd>
            <dt>{{ t('userDetail.note') }}</dt>
            <dd class="pre">{{ user.note || '—' }}</dd>
            <dt>{{ t('userDetail.initialized') }}</dt>
            <dd>
              <StatusBadge
                :tone="user.account_initialized ? 'success' : 'neutral'"
                :text="user.account_initialized ? t('userDetail.initializedYes') : t('userDetail.initializedNo')"
              />
            </dd>
            <dt>
              {{ t('userDetail.epoch') }}
              <InfoTip :text="t('userDetail.epochTip')" />
            </dt>
            <dd class="mono">{{ user.account_epoch }}</dd>
            <dt>{{ t('userDetail.totp') }}</dt>
            <dd>
              <StatusBadge :tone="user.totp_enabled ? 'success' : 'neutral'" :text="user.totp_enabled ? t('userDetail.totpOn') : t('userDetail.totpOff')" />
              <span v-if="user.require_totp" class="muted small">{{ t('userDetail.requireTotp') }}</span>
            </dd>
            <dt>{{ t('userDetail.lastLogin') }}</dt>
            <dd>
              <template v-if="user.last_login_at">{{ dateTime(user.last_login_at, true) }} <span class="muted small">{{ fromNow(user.last_login_at) }}</span></template>
              <span v-else class="muted">{{ t('common.never') }}</span>
            </dd>
            <dt>{{ t('userDetail.createdAt') }}</dt>
            <dd>{{ dateTime(user.created_at, true) }}</dd>
          </dl>
          <a-skeleton v-else active />
        </div>
      </section>

      <section class="panel devices">
        <div class="panel-head">
          {{ t('userDetail.devices') }}
          <span class="count muted">{{ num(devicesTotal) }}</span>
          <span class="spacer" />
          <a-button type="link" size="small" @click="router.push({ path: '/admin/devices', query: { user_id: id } })">
            {{ t('userDetail.viewInDevices') }}
          </a-button>
        </div>
        <a-table
          :columns="deviceColumns"
          :data-source="devices"
          row-key="id"
          :loading="devicesLoading"
          :pagination="false"
          :scroll="{ x: 720 }"
          :locale="{ emptyText: t('userDetail.noDevices') }"
        >
          <template #bodyCell="{ column, record }">
            <template v-if="column.key === 'device'">
              <div class="cell-main">
                <PlatformIcon :platform="record.platform" boxed />
                <div class="min0">
                  <div class="name">{{ record.hostname }}</div>
                  <div class="sub">{{ record.os_version }} · {{ record.arch }}</div>
                </div>
              </div>
            </template>
            <template v-else-if="column.key === 'kind'">
              <a-tag :bordered="false">{{ deviceKindLabel(record.kind) }}</a-tag>
            </template>
            <template v-else-if="column.key === 'binding'">
              <StatusBadge
                v-if="bindingOf(record as Device)"
                :tone="accountStatusTone[bindingOf(record as Device)!.status]"
                :text="accountStatusLabel(bindingOf(record as Device)!.status)"
              />
            </template>
            <template v-else-if="column.key === 'online'">
              <StatusBadge v-if="record.online" tone="success" :text="t('devices.online')" />
              <span v-else class="muted">{{ t('devices.lastSeen', { time: fromNow(record.last_seen_at) }) }}</span>
            </template>
          </template>
        </a-table>
      </section>

      <UserFormModal v-model:open="formOpen" :user="user" @saved="onChanged" />
      <UserActionsHost ref="host" @changed="onChanged" @refresh="loadUser" @deleted="router.replace('/admin/users')" />
    </template>
  </div>
</template>

<style scoped>
.back {
  margin-left: -6px;
}
.avatar.big {
  width: 40px;
  height: 40px;
  border-radius: 10px;
  font-size: 14px;
}
.title-block {
  display: flex;
  flex-direction: column;
  margin-right: 6px;
}
.title-block .sub {
  color: var(--lg-text-3);
}
.devices {
  margin-top: 16px;
}
.kv {
  display: grid;
  grid-template-columns: max-content minmax(0, 1fr);
  gap: 12px 20px;
  margin: 0;
}
.kv dt {
  color: var(--lg-text-3);
  font-size: 13px;
  white-space: nowrap;
}
.kv dd {
  margin: 0;
  min-width: 0;
  overflow-wrap: anywhere;
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}
.pre {
  white-space: pre-wrap;
}
.small {
  font-size: 12px;
}
.count {
  font-weight: 500;
  font-size: 13px;
}
.min0 {
  min-width: 0;
}
</style>
