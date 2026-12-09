<script setup lang="ts">
import { computed, onMounted, onUnmounted, reactive, ref } from 'vue'
import { PlusOutlined } from '@antdv-next/icons'
import * as api from '@/api'
import type { NodeInvite, NodeList, RelayNode } from '@/api'
import CopyText from '@/components/CopyText.vue'
import InfoTip from '@/components/InfoTip.vue'
import StatusBadge from '@/components/StatusBadge.vue'
import { t } from '@/locales'
import { toast } from '@/utils/feedback'
import { bytes, dateTime, fromNow } from '@/utils/format'

// 中转节点（从服务器）：只做中转与打洞的地址探测，账号与设备都在本服务器。
// 每次连接按「给设备指定的节点 > 两端延迟之和最小」选一台中转；节点不在线时自动改用别的或本服务器
const data = ref<NodeList | null>(null)
const loading = ref(false)

async function load() {
  loading.value = true
  try {
    data.value = await api.listNodes()
  } catch {
    /* 已统一提示 */
  } finally {
    loading.value = false
  }
}
let timer: number | undefined
onMounted(() => {
  load()
  timer = window.setInterval(load, 10_000)
})
onUnmounted(() => window.clearInterval(timer))

const rows = computed(() => data.value?.items ?? [])

const columns = computed(() => [
  { title: t('nodes.colNode'), key: 'node' },
  { title: t('nodes.colAddress'), key: 'addr', width: 230 },
  { title: t('nodes.colStatus'), key: 'status', width: 150 },
  { title: t('nodes.colLoad'), key: 'load', width: 150 },
  { title: t('nodes.colProbe'), key: 'probe', width: 170 },
  { title: t('nodes.colTraffic'), key: 'traffic', width: 120 },
  { title: '', key: 'actions', width: 200, align: 'right' as const },
])

async function toggle(n: RelayNode) {
  try {
    await api.updateNode(n.id, { enabled: !n.enabled })
    toast.success(n.enabled ? t('nodes.disabled') : t('nodes.enabled'))
    load()
  } catch {
    /* 已统一提示 */
  }
}

async function remove(n: RelayNode) {
  try {
    await api.deleteNode(n.id)
    toast.success(t('common.deleted'))
    load()
  } catch {
    /* 已统一提示 */
  }
}

// 改名
const rename = reactive({ open: false, id: 0, name: '', busy: false })
function openRename(n: RelayNode) {
  Object.assign(rename, { open: true, id: n.id, name: n.name })
}
async function saveRename() {
  const name = rename.name.trim()
  if (!name) return
  rename.busy = true
  try {
    await api.updateNode(rename.id, { name })
    rename.open = false
    load()
  } catch {
    /* 已统一提示 */
  } finally {
    rename.busy = false
  }
}

// 生成加入码
const invite = reactive({ open: false, name: '', busy: false, result: null as NodeInvite | null })
function openInvite() {
  Object.assign(invite, { open: true, name: '', result: null })
}
async function createInvite() {
  const name = invite.name.trim()
  if (!name) return
  invite.busy = true
  try {
    invite.result = await api.inviteNode(name)
  } catch {
    /* 已统一提示 */
  } finally {
    invite.busy = false
  }
}
function closeInvite() {
  invite.open = false
  load()
}
</script>

<template>
  <div class="page">
    <div class="page-head">
      <h1>{{ t('nodes.title') }}</h1>
      <InfoTip :text="t('nodes.info')" />
      <span class="count">{{ rows.length }}</span>
      <span class="spacer" />
      <a-button type="primary" @click="openInvite">
        <template #icon><PlusOutlined /></template>
        {{ t('nodes.add') }}
      </a-button>
    </div>

    <div v-if="data" class="primary panel">
      <span class="secondary nowrap">{{ t('nodes.primary') }}</span>
      <div class="addr"><CopyText :text="data.primary.address" mono /></div>
      <span class="secondary nowrap">{{ t('nodes.primaryConnections', { n: data.primary.connections }) }}</span>
      <span v-if="data.probe_devices && data.primary.probe.measured" class="secondary nowrap">
        {{ t('nodes.probeMedian', { ms: data.primary.probe.rtt_ms }) }}
      </span>
    </div>

    <div class="panel">
      <a-table :columns="columns" :data-source="rows" row-key="id" :loading="loading && !data" :pagination="false" :scroll="{ x: 980 }">
        <template #emptyText>
          <div class="empty">{{ t('nodes.empty') }}</div>
        </template>
        <template #bodyCell="{ column, record }">
          <template v-if="column.key === 'node'">
            <div class="name">{{ record.name }}</div>
            <div class="muted mono small">#{{ record.id }} · {{ record.version || '—' }}</div>
          </template>
          <template v-else-if="column.key === 'addr'">
            <div class="mono">{{ record.host }}:{{ record.port }}</div>
            <div v-if="record.ip && record.ip !== record.host" class="muted mono small">{{ t('nodes.from', { ip: record.ip }) }}</div>
          </template>
          <template v-else-if="column.key === 'status'">
            <StatusBadge v-if="!record.enabled" tone="neutral" :text="t('nodes.stateDisabled')" />
            <StatusBadge v-else-if="record.online" tone="success" :text="t('nodes.stateOnline')" />
            <a-tooltip v-else :title="record.last_seen_at ? dateTime(record.last_seen_at, true) : undefined">
              <StatusBadge tone="warning" :text="record.last_seen_at ? t('nodes.stateOfflineSince', { time: fromNow(record.last_seen_at) }) : t('nodes.stateNever')" />
            </a-tooltip>
          </template>
          <template v-else-if="column.key === 'load'">
            <div>{{ t('nodes.connections', { n: record.connections }) }}</div>
            <div v-if="record.pinned_devices" class="muted small">{{ t('nodes.pinned', { n: record.pinned_devices }) }}</div>
          </template>
          <template v-else-if="column.key === 'probe'">
            <span v-if="!record.online || !record.enabled" class="muted">—</span>
            <template v-else-if="!data?.probe_devices">
              <span class="muted">{{ t('nodes.probeNone') }}</span>
            </template>
            <template v-else-if="record.probe.measured === 0">
              <a-tooltip :title="t('nodes.probeUnreachableInfo')">
                <StatusBadge tone="danger" :text="t('nodes.probeUnreachable')" />
              </a-tooltip>
            </template>
            <template v-else>
              <div>{{ t('nodes.probeMedian', { ms: record.probe.rtt_ms }) }}</div>
              <div class="muted small">
                {{ t('nodes.probeMeasured', { n: record.probe.measured, total: data.probe_devices }) }}
              </div>
            </template>
          </template>
          <template v-else-if="column.key === 'traffic'">
            <span class="secondary">{{ bytes(record.relay_bytes) }}</span>
          </template>
          <template v-else-if="column.key === 'actions'">
            <a-button type="link" size="small" @click="openRename(record as RelayNode)">{{ t('nodes.rename') }}</a-button>
            <a-button type="link" size="small" @click="toggle(record as RelayNode)">{{ record.enabled ? t('nodes.disable') : t('nodes.enable') }}</a-button>
            <a-popconfirm
              :title="t('nodes.confirmDelete', { name: record.name })"
              :ok-text="t('common.delete')"
              :ok-button-props="{ danger: true }"
              placement="topRight"
              @confirm="remove(record as RelayNode)"
            >
              <a-button type="link" size="small" danger>{{ t('common.delete') }}</a-button>
            </a-popconfirm>
          </template>
        </template>
      </a-table>
    </div>

    <a-modal :open="invite.open" :title="t('nodes.inviteTitle')" :width="560" destroy-on-hidden :footer="null" @cancel="closeInvite">
      <template v-if="!invite.result">
        <a-form layout="vertical" class="form" @submit.prevent="createInvite">
          <a-form-item :label="t('nodes.name')" class="last">
            <a-input v-model:value="invite.name" autofocus :maxlength="40" :placeholder="t('nodes.namePlaceholder')" autocomplete="off" @press-enter="createInvite" />
          </a-form-item>
        </a-form>
        <div class="foot">
          <a-button @click="closeInvite">{{ t('common.cancel') }}</a-button>
          <a-button type="primary" :loading="invite.busy" :disabled="!invite.name.trim()" @click="createInvite">{{ t('nodes.generate') }}</a-button>
        </div>
      </template>
      <template v-else>
        <div class="step">{{ t('nodes.step1') }}</div>
        <CopyText :text="invite.result.code" mono large />
        <div class="step">
          {{ t('nodes.step2') }}
          <InfoTip :text="t('nodes.step2Info')" />
        </div>
        <div class="cmd"><CopyText :text="invite.result.command" mono block wrap /></div>
        <div class="muted small expires">{{ t('nodes.expires', { time: dateTime(invite.result.expires_at) }) }}</div>
        <div class="foot">
          <a-button type="primary" @click="closeInvite">{{ t('common.done') }}</a-button>
        </div>
      </template>
    </a-modal>

    <a-modal v-model:open="rename.open" :title="t('nodes.rename')" :width="400" :confirm-loading="rename.busy" destroy-on-hidden @ok="saveRename">
      <a-input v-model:value="rename.name" :maxlength="40" class="form" @press-enter="saveRename" />
    </a-modal>
  </div>
</template>

<style scoped>
.primary {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 12px 16px;
  margin-bottom: 12px;
}
.nowrap {
  white-space: nowrap;
}
.addr {
  flex: 1;
  min-width: 0;
  overflow: hidden;
}
.name {
  font-weight: 500;
}
.small {
  font-size: 12px;
}
.empty {
  padding: 24px 0;
}
.form {
  margin-top: 8px;
}
.last {
  margin-bottom: 0;
}
.foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  margin-top: 20px;
}
.step {
  margin: 12px 0 6px;
  font-weight: 500;
}
.cmd {
  font-size: 12px;
  padding: 10px 12px;
  border-radius: 8px;
  background: var(--fill-secondary, rgba(0, 0, 0, 0.04));
}
.expires {
  margin-top: 12px;
}
</style>
