import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { Search } from 'lucide-react'
import { startOfDay, endOfDay, subDays } from 'date-fns'
import { useActivityLogStore, useAuthStore, useStaffStore } from '../store'
import { useT, fmtDateTime } from '../utils/helpers'
import { useDocumentTitle } from '../hooks/useDocumentTitle'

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
  added:       'badge-green',
  'logged in':  'badge-blue',
  'logged out': 'badge-gray',
}

// The only action strings the app ever writes (every logActivity/
// logSessionEvent call site in src/store/index.js) — the Action filter's
// options, so it only ever offers values that can actually match a row.
const ACTION_OPTIONS = Object.keys(ACTION_BADGE).map(a => ({ value: a, label: a.replace(/\b\w/g, c => c.toUpperCase()) }))

const ENTITY_LABEL = { staff: 'Staff', product: 'Product', category: 'Category', customer: 'Customer', refund: 'Refund', serial: 'Serial', return: 'Return', session: 'Session', sale: 'Sale', settings: 'Settings', reward: 'Reward' }

const ROWS_PER_PAGE_KEY = 'gapuz_activity_log_rows_per_page'
const MIN_ROWS = 5
const RESIZE_DEBOUNCE_MS = 150

function loadRowsPerPageSetting() {
  try {
    const saved = localStorage.getItem(ROWS_PER_PAGE_KEY)
    if (saved === 'auto') return 'auto'
    const n = Number(saved)
    if ([10, 25, 50].includes(n)) return n
  } catch { /* localStorage unavailable (private mode, etc.) — fall back below */ }
  return 'auto'
}

function saveRowsPerPageSetting(v) {
  try { localStorage.setItem(ROWS_PER_PAGE_KEY, String(v)) } catch { /* ignore — not essential */ }
}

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
  const { pageRows, pageTotal, pageLoading, fetchActivityLogPage } = useActivityLogStore()
  const staff = useStaffStore(s => s.staff)

  // ── Filters ──────────────────────────────────────────────────────
  const [search, setSearch] = useState('')
  const [appliedSearch, setAppliedSearch] = useState('')
  const [filterAction, setFilterAction] = useState('')
  const [filterActorId, setFilterActorId] = useState('')
  const [datePreset, setDatePreset] = useState('all') // all | today | 7d | 30d | custom
  const [customStart, setCustomStart] = useState('')
  const [customEnd, setCustomEnd] = useState('')
  const [page, setPage] = useState(1)

  // Debounce the search box into a server query (300ms) — every other
  // filter below applies immediately since changing a dropdown is already
  // a deliberate, single action, unlike typing.
  useEffect(() => {
    const timer = setTimeout(() => { setAppliedSearch(search); setPage(1) }, 300)
    return () => clearTimeout(timer)
  }, [search])

  const changeAction = (v) => { setFilterAction(v); setPage(1) }
  const changeActor = (v) => { setFilterActorId(v); setPage(1) }
  const changeDatePreset = (v) => { setDatePreset(v); setPage(1) }
  const changeCustomStart = (v) => { setCustomStart(v); setPage(1) }
  const changeCustomEnd = (v) => { setCustomEnd(v); setPage(1) }

  const filtersActive = !!search || !!filterAction || !!filterActorId || datePreset !== 'all'
  const clearFilters = () => {
    setSearch(''); setAppliedSearch(''); setFilterAction(''); setFilterActorId('')
    setDatePreset('all'); setCustomStart(''); setCustomEnd(''); setPage(1)
  }

  const { dateFrom, dateTo } = useMemo(() => {
    const now = new Date()
    if (datePreset === 'today') return { dateFrom: startOfDay(now).toISOString(), dateTo: endOfDay(now).toISOString() }
    if (datePreset === '7d')    return { dateFrom: startOfDay(subDays(now, 6)).toISOString(), dateTo: endOfDay(now).toISOString() }
    if (datePreset === '30d')   return { dateFrom: startOfDay(subDays(now, 29)).toISOString(), dateTo: endOfDay(now).toISOString() }
    if (datePreset === 'custom') {
      return {
        dateFrom: customStart ? startOfDay(new Date(`${customStart}T00:00:00`)).toISOString() : null,
        dateTo:   customEnd   ? endOfDay(new Date(`${customEnd}T00:00:00`)).toISOString()   : null,
      }
    }
    return { dateFrom: null, dateTo: null }
  }, [datePreset, customStart, customEnd])

  // ── Rows-per-page: Auto (fills the screen) or a fixed 10/25/50 ────
  const [rowsPerPageSetting, setRowsPerPageSetting] = useState(loadRowsPerPageSetting)
  const changeRowsPerPage = (v) => { setRowsPerPageSetting(v); saveRowsPerPageSetting(v); setPage(1) }

  const containerRef = useRef(null)
  const theadRef = useRef(null)
  const firstRowRef = useRef(null)
  const [rowHeight, setRowHeight] = useState(42)
  const [theadHeight, setTheadHeight] = useState(41)
  const [autoPageSize, setAutoPageSize] = useState(10)

  // Measure the rendered header/row heights after every paint — cheap,
  // and React bails out of the state update (no re-render) once the
  // numbers stop changing, so this settles after a render or two.
  useLayoutEffect(() => {
    if (theadRef.current) setTheadHeight(theadRef.current.offsetHeight)
    if (firstRowRef.current) setRowHeight(firstRowRef.current.offsetHeight)
  })

  // Recomputes how many rows fit in the scroll container's actual
  // available height — fires once on mount and again on every resize
  // (debounced ~150ms), so "Auto" always matches the real screen, not a
  // fixed guess.
  useEffect(() => {
    const el = containerRef.current
    if (!el) return
    let timer = null
    const recompute = () => {
      const available = el.clientHeight - theadHeight
      setAutoPageSize(Math.max(MIN_ROWS, Math.floor(available / rowHeight)))
    }
    recompute()
    const ro = new ResizeObserver(() => {
      clearTimeout(timer)
      timer = setTimeout(recompute, RESIZE_DEBOUNCE_MS)
    })
    ro.observe(el)
    return () => { clearTimeout(timer); ro.disconnect() }
  }, [rowHeight, theadHeight])

  const effectivePageSize = rowsPerPageSetting === 'auto' ? autoPageSize : rowsPerPageSetting

  const totalPages = Math.max(1, Math.ceil(pageTotal / effectivePageSize))
  useEffect(() => { if (page > totalPages) setPage(totalPages) }, [totalPages]) // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    fetchActivityLogPage({
      page, pageSize: effectivePageSize, search: appliedSearch,
      action: filterAction, actorId: filterActorId, dateFrom, dateTo, isAdmin,
    })
  }, [page, effectivePageSize, appliedSearch, filterAction, filterActorId, dateFrom, dateTo, isAdmin, fetchActivityLogPage])

  const startIdx = pageTotal === 0 ? 0 : (page - 1) * effectivePageSize + 1
  const endIdx = Math.min(page * effectivePageSize, pageTotal)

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

  // Login/logout rows have entityType 'session' AND entityLabel 'Session'
  // (see logSessionEvent in src/store/index.js) — showing both reads as
  // "Session · Session". Just the one word, or the browser/device if that
  // ever gets captured there instead.
  const itemText = (l) => {
    if (l.entityType === 'session') return l.entityLabel || 'Session'
    const base = ENTITY_LABEL[l.entityType] || l.entityType
    return l.entityLabel ? `${base} · ${l.entityLabel}` : base
  }

  const selectStyle = { fontSize: 13, padding: '9px 10px' }

  return (
    <div style={{ height: '100%', overflow: 'hidden', display: 'flex', flexDirection: 'column', padding: '12px 20px 20px', gap: 10 }}>
      <div style={{ fontSize: 11.5, color: 'var(--text3)', flexShrink: 0, marginTop: -4 }}>{t('purge_note')}</div>

      <div style={{ display: 'flex', gap: 8, flexShrink: 0, flexWrap: 'wrap', alignItems: 'center' }}>
        <div style={{ position: 'relative', maxWidth: 280, minWidth: 180, flex: 1 }}>
          <div style={{ position: 'absolute', left: 14, top: '50%', transform: 'translateY(-50%)', pointerEvents: 'none', display: 'flex', alignItems: 'center', opacity: 0.6 }}>
            <Search size={15} />
          </div>
          <input className="input-field" style={{ paddingLeft: 40, width: '100%' }} placeholder={t('search_logs')} value={search} onChange={e => setSearch(e.target.value)} />
        </div>

        <select className="select-field" style={selectStyle} value={filterAction} onChange={e => changeAction(e.target.value)}>
          <option value="">All Actions</option>
          {ACTION_OPTIONS.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}
        </select>

        {isAdmin && (
          <select className="select-field" style={selectStyle} value={filterActorId} onChange={e => changeActor(e.target.value)}>
            <option value="">All Users</option>
            {staff.slice().sort((a, b) => a.name.localeCompare(b.name)).map(s => <option key={s.id} value={s.id}>{s.name}</option>)}
          </select>
        )}

        <select className="select-field" style={selectStyle} value={datePreset} onChange={e => changeDatePreset(e.target.value)}>
          <option value="all">All Dates</option>
          <option value="today">Today</option>
          <option value="7d">Last 7 days</option>
          <option value="30d">Last 30 days</option>
          <option value="custom">Custom</option>
        </select>

        {datePreset === 'custom' && (
          <>
            <input type="date" className="input-field" style={{ width: 140 }} value={customStart} max={customEnd || undefined} onChange={e => changeCustomStart(e.target.value)} />
            <input type="date" className="input-field" style={{ width: 140 }} value={customEnd} min={customStart || undefined} onChange={e => changeCustomEnd(e.target.value)} />
          </>
        )}

        {filtersActive && (
          <button onClick={clearFilters} style={{ background: 'none', border: 'none', color: 'var(--accent)', fontSize: 12, fontWeight: 600, cursor: 'pointer', padding: '0 4px', whiteSpace: 'nowrap' }}>
            Clear filters
          </button>
        )}
      </div>

      <div className="tbl-wrap" ref={containerRef} style={{ flex: 1, minHeight: 0, overflowY: 'auto', overflowX: 'auto' }}>
        <table>
          <thead ref={theadRef}>
            <tr>
              {[t('when'), t('actor'), t('action'), t('entity'), 'Details'].map(h => (
                <th key={h} style={{ position: 'sticky', top: 0, background: 'var(--bg3)', zIndex: 1 }}>{h}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {pageLoading ? <tr><td colSpan={5} style={{ textAlign: 'center', padding: 40, color: 'var(--text3)' }}>
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 10 }}>
                <Spinner size={18} color="var(--accent)" />
                {t('loading')}
              </div>
            </td></tr>
              : pageRows.length === 0 ? <tr><td colSpan={5} style={{ textAlign: 'center', padding: 40, color: 'var(--text3)' }}>{t('no_logs')}</td></tr>
                : pageRows.map((l, idx) => {
                  const details = detailsText(l.details)
                  return (
                    <tr key={l.id} ref={idx === 0 ? firstRowRef : undefined}>
                      <td style={{ fontSize: 12, color: 'var(--text2)', whiteSpace: 'nowrap' }}>{fmtDateTime(l.createdAt)}</td>
                      <td style={{ fontWeight: 600, fontSize: 13, color: 'var(--text)' }}>{l.actorName}</td>
                      <td><span className={`badge ${ACTION_BADGE[l.action] || 'badge-accent'}`} style={{ fontSize: 10, textTransform: 'capitalize' }}>{l.action}</span></td>
                      <td style={{ fontSize: 12.5, color: 'var(--text2)' }}>{itemText(l)}</td>
                      <td style={{ fontSize: 11.5, color: 'var(--text3)' }}>{details || <span style={{ opacity: 0.5 }}>—</span>}</td>
                    </tr>
                  )
                })}
          </tbody>
        </table>
      </div>

      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10, flexWrap: 'wrap', paddingTop: 12, marginTop: 4, borderTop: '1px solid var(--border)', flexShrink: 0 }}>
        <div style={{ fontSize: 11, color: 'var(--text3)' }}>Showing {startIdx}–{endIdx} of {pageTotal}</div>
        <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
          <label style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 11, color: 'var(--text3)', fontWeight: 600 }}>
            Show:
            <select className="select-field" style={{ padding: '4px 8px', fontSize: 11 }} value={String(rowsPerPageSetting)} onChange={e => changeRowsPerPage(e.target.value === 'auto' ? 'auto' : Number(e.target.value))}>
              <option value="auto">Auto</option>
              <option value="10">10</option>
              <option value="25">25</option>
              <option value="50">50</option>
            </select>
          </label>
          <button onClick={() => setPage(p => Math.max(1, p - 1))} disabled={page <= 1} className="btn-secondary"
            style={{ padding: '5px 10px', fontSize: 11, gap: 5, opacity: page <= 1 ? 0.5 : 1, cursor: page <= 1 ? 'not-allowed' : 'pointer' }}>
            <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round"><path d="m15 18-6-6 6-6"/></svg>
            Back
          </button>
          <div style={{ fontSize: 11.5, color: 'var(--text3)', fontWeight: 600, whiteSpace: 'nowrap' }}>Page {page} of {totalPages}</div>
          <button onClick={() => setPage(p => Math.min(totalPages, p + 1))} disabled={page >= totalPages} className="btn-secondary"
            style={{ padding: '5px 10px', fontSize: 11, gap: 5, opacity: page >= totalPages ? 0.5 : 1, cursor: page >= totalPages ? 'not-allowed' : 'pointer' }}>
            Next
            <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round"><path d="m9 18 6-6-6-6"/></svg>
          </button>
        </div>
      </div>
    </div>
  )
}
