import { useState } from 'react'
import { Search } from 'lucide-react'
import { useActivityLogStore, useAuthStore } from '../store'
import { useT, fmtDateTime } from '../utils/helpers'
import { useDocumentTitle } from '../hooks/useDocumentTitle'
import { usePagination } from '../hooks/usePagination'
import Pagination from '../components/Pagination'

const ACTION_BADGE = {
  created:     'badge-green',
  updated:     'badge-blue',
  deleted:     'badge-red',
  approved:    'badge-green',
  rejected:    'badge-red',
  suspended:   'badge-red',
  reactivated: 'badge-green',
  upgraded:    'badge-green',
  restocked:   'badge-yellow',
  submitted:   'badge-accent',
  completed:   'badge-green',
  redeemed:    'badge-accent',
  claimed:     'badge-accent',
  email:       'badge-blue',
  voided:      'badge-red',
  'logged in':  'badge-blue',
  'logged out': 'badge-gray',
}

const ENTITY_LABEL = { staff: 'Staff', product: 'Product', category: 'Category', customer: 'Customer', refund: 'Refund', serial: 'Serial', return: 'Return', session: 'Session', sale: 'Sale', settings: 'Settings', reward: 'Reward' }

function Spinner({ size = 14, color = 'currentColor' }) {
  return (
    <svg className="animate-spin" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke={color} strokeWidth="2.5" strokeLinecap="round">
      <path d="M21 12a9 9 0 1 1-9-9" />
    </svg>
  )
}

export default function ActivityLog() {
  const { role } = useAuthStore()
  const isAdmin = role === 'admin'
  const t = useT()
  useDocumentTitle(isAdmin ? t('activity_log') : t('my_activity'))
  const { logs, loading } = useActivityLogStore()
  const [search, setSearch] = useState('')

  const filtered = logs.filter(l => {
    const q = search.trim().toLowerCase()
    if (!q) return true
    // A cashier only ever gets back their own rows (RLS-enforced), so every
    // actorName here is already "them" — matching on staff name is a dead
    // filter for that role. Only an admin, who sees everyone's rows, can
    // search by staff name.
    return (isAdmin && l.actorName?.toLowerCase().includes(q)) || l.entityLabel?.toLowerCase().includes(q) || l.action?.toLowerCase().includes(q)
  })

  const pg = usePagination(filtered)

  const detailsText = (d) => {
    if (!d) return ''
    if (d.roleChange) return `Role: ${d.roleChange}`
    if (d.qty != null) return `+${d.qty} (now ${d.newStock})`
    if (d.count != null) return `${d.count} serial${d.count===1?'':'s'}`
    if (d.serialNumber) return d.serialNumber
    if (d.reason) return `Reason: ${d.reason}`
    if (d.decisionAction && d.emailStatus) {
      const actionLabel = d.decisionAction.charAt(0).toUpperCase() + d.decisionAction.slice(1)
      const emailPart = d.emailStatus === 'sent' ? 'customer notified' : d.emailStatus === 'skipped' ? 'no email on file' : 'email failed'
      return `${actionLabel} – ${emailPart}`
    }
    if (d.emailStatus) return d.emailStatus === 'sent' ? `Email sent to ${d.email}` : d.emailStatus === 'skipped' ? 'No email on file' : 'Email could not be sent'
    if (d.tierReached) return `Reached ${d.tierReached} · ${Number(d.points).toLocaleString()} pts`
    if (d.tier) return `${d.tier.charAt(0).toUpperCase()}${d.tier.slice(1)} tier reward${d.redemptionNo ? ` · ${d.redemptionNo}` : ''}${d.customerName ? ` · ${d.customerName}` : ''}`
    if (d.pointsUsed != null) return `${d.pointsUsed} pts${d.redemptionNo ? ` · ${d.redemptionNo}` : ''}${d.customerName ? ` · ${d.customerName}` : ''}`
    if (d.total != null) return `₱${Number(d.total).toLocaleString()}${d.gcashReference ? ` · GCash Ref. No.: ${d.gcashReference}` : ''}`
    return ''
  }

  return (
    <div style={{ height: '100%', overflow: 'hidden', display: 'flex', flexDirection: 'column', padding: '12px 20px 20px', gap: 16 }}>
      <div style={{ position: 'relative', maxWidth: 280, flexShrink: 0 }}>
        <div style={{ position: 'absolute', left: 14, top: '50%', transform: 'translateY(-50%)', pointerEvents: 'none', display: 'flex', alignItems: 'center', opacity: 0.6 }}>
          <Search size={15} />
        </div>
        <input className="input-field" style={{ paddingLeft: 40, width: '100%' }} placeholder={t('search_logs')} value={search} onChange={e => { setSearch(e.target.value); pg.setPage(1) }} />
      </div>

      <div style={{ flex: 1, overflowY: 'auto' }}>
        <div className="tbl-wrap">
          <table>
            <thead><tr>{[t('when'), t('actor'), t('action'), t('entity'), 'Details'].map(h => <th key={h}>{h}</th>)}</tr></thead>
            <tbody>
              {loading ? <tr><td colSpan={5} style={{ textAlign: 'center', padding: 40, color: 'var(--text3)' }}>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 10 }}>
                  <Spinner size={18} color="var(--accent)" />
                  {t('loading')}
                </div>
              </td></tr>
                : pg.pageItems.length === 0 ? <tr><td colSpan={5} style={{ textAlign: 'center', padding: 40, color: 'var(--text3)' }}>{t('no_logs')}</td></tr>
                  : pg.pageItems.map(l => (
                    <tr key={l.id}>
                      <td style={{ fontSize: 12, color: 'var(--text2)', whiteSpace: 'nowrap' }}>{fmtDateTime(l.createdAt)}</td>
                      <td style={{ fontWeight: 600, fontSize: 13, color: 'var(--text)' }}>{l.actorName}</td>
                      <td><span className={`badge ${ACTION_BADGE[l.action] || 'badge-accent'}`} style={{ fontSize: 10, textTransform: 'capitalize' }}>{l.action}</span></td>
                      <td style={{ fontSize: 12.5, color: 'var(--text2)' }}>{ENTITY_LABEL[l.entityType] || l.entityType} {l.entityLabel ? `· ${l.entityLabel}` : ''}</td>
                      <td style={{ fontSize: 11.5, color: 'var(--text3)' }}>{detailsText(l.details)}</td>
                    </tr>
                  ))}
            </tbody>
          </table>
        </div>
      </div>

      <Pagination {...pg}/>
    </div>
  )
}
