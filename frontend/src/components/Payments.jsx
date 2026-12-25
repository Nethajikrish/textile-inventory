import { useEffect, useRef, useState } from 'react';
import { money } from '../utils/format';

// How a bill is paid. Must match the server's list (backend/helpers/bill.php PAYMENT_MODES).
export const PAYMENT_MODES = [
  { id: 'cash', name: 'Cash' },
  { id: 'upi', name: 'UPI' },
  { id: 'card', name: 'Card' },
  { id: 'bank', name: 'Bank transfer' },
];
export const modeName = (id) => PAYMENT_MODES.find((m) => m.id === id)?.name || id;

const r2 = (n) => Math.round((Number(n) || 0) * 100) / 100;
const paidOf = (rows) => r2(rows.reduce((s, p) => s + (Number(p.amount) || 0), 0));

// Payment rows for the New Invoice screen. The first row is Cash and follows the amount due until the cashier
// edits it, so an all-cash bill needs no typing. Alt+P adds a row pre-filled with what is still to pay.
// Returns { rows, error, view } where rows are ready for the API and error says why the bill can't be saved yet.
// hasCredit: an exchange credit is used on this bill (so a zero amount due means the credit covers it).
export function usePayments(due, hasCredit = false) {
  due = r2(Math.max(0, due));
  const [rows, setRows] = useState([{ mode: 'cash', amount: '', reference: '' }]);
  const [follow, setFollow] = useState(true); // first row tracks the amount due
  const [received, setReceived] = useState('');
  const amountRefs = useRef([]);
  const focusRow = useRef(null);

  const effective = follow ? [{ ...rows[0], amount: due ? due.toFixed(2) : '' }, ...rows.slice(1)] : rows;
  const paid = paidOf(effective);
  const remaining = r2(due - paid);

  const update = (i, patch) => {
    setFollow(false);
    setRows(effective.map((p, j) => (j === i ? { ...p, ...patch } : p)));
  };
  const add = () => {
    const left = r2(due - paidOf(effective));
    setFollow(false);
    focusRow.current = effective.length;
    setRows([...effective, { mode: effective.some((p) => p.mode === 'upi') ? 'card' : 'upi', amount: left > 0 ? left.toFixed(2) : '', reference: '' }]);
  };
  const remove = (i) => {
    setFollow(false);
    setRows(effective.length > 1 ? effective.filter((_, j) => j !== i) : [{ mode: 'cash', amount: '', reference: '' }]);
  };

  useEffect(() => {
    if (focusRow.current === null) return;
    amountRefs.current[focusRow.current]?.select();
    focusRow.current = null;
  });

  // Alt+P adds a payment from anywhere on the page.
  useEffect(() => {
    const onKey = (e) => {
      if (e.altKey && e.key.toLowerCase() === 'p' && due > 0) { e.preventDefault(); add(); }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  const filled = effective.filter((p) => Number(p.amount) || p.reference);
  const error = due === 0 ? ''
    : filled.some((p) => !(Number(p.amount) > 0)) ? 'Each payment amount must be more than zero'
    : remaining > 0.005 ? `Payments are short by ${money(remaining)}`
    : remaining < -0.005 ? `Payments are ${money(-remaining)} more than the amount due`
    : '';
  const apiRows = due === 0 ? [] : filled.map((p) => ({ mode: p.mode, amount: r2(p.amount), reference: p.reference.trim() || undefined }));

  const cash = r2(effective.filter((p) => p.mode === 'cash').reduce((s, p) => s + (Number(p.amount) || 0), 0));
  const change = r2((Number(received) || 0) - cash);

  const view = (
    <div className="space-y-2 rounded border border-slate-200 p-3">
      <div className="flex items-baseline justify-between">
        <span className="text-sm font-medium text-slate-700">Payment</span>
        <span className="text-sm">Amount due <span className="font-semibold">{money(due)}</span></span>
      </div>
      {due === 0 ? (
        <p className="text-sm text-slate-500">{hasCredit ? 'Nothing to pay: the exchange credit covers this bill.' : 'Add items to the bill.'}</p>
      ) : (
        <>
          {effective.map((p, i) => (
            <div key={i} className="flex items-center gap-2">
              <select
                value={p.mode}
                onChange={(e) => update(i, e.target.value === 'cash' ? { mode: 'cash', reference: '' } : { mode: e.target.value })}
                className="w-36 rounded border border-slate-300 px-2 py-1.5 text-sm"
                aria-label="Payment mode"
              >
                {PAYMENT_MODES.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
              </select>
              <input
                ref={(el) => { amountRefs.current[i] = el; }}
                type="number" min="0" step="0.01" value={p.amount}
                onChange={(e) => update(i, { amount: e.target.value })}
                className="w-32 rounded border border-slate-300 px-2 py-1.5 text-right text-sm"
                aria-label="Amount"
              />
              {p.mode !== 'cash' && (
                <input
                  value={p.reference} maxLength={60}
                  onChange={(e) => update(i, { reference: e.target.value })}
                  placeholder={p.mode === 'upi' ? 'UPI txn id (optional)' : p.mode === 'card' ? 'Card last 4 (optional)' : 'Reference (optional)'}
                  className="w-48 rounded border border-slate-300 px-2 py-1.5 text-sm"
                />
              )}
              {effective.length > 1 && (
                <button type="button" onClick={() => remove(i)} className="text-slate-400 hover:text-red-600" title="Remove payment">✕</button>
              )}
            </div>
          ))}
          <button type="button" onClick={add} className="text-xs text-indigo-600 hover:underline">+ Add payment (Alt+P)</button>
          <div className="flex justify-between border-t pt-2 text-sm">
            <span>Paid {money(paid)}</span>
            <span className={Math.abs(remaining) > 0.005 ? 'font-semibold text-red-600' : 'text-green-700'}>
              {remaining < -0.005 ? `Excess ${money(-remaining)}` : `Remaining ${money(Math.max(0, remaining))}`}
            </span>
          </div>
          {cash > 0 && (
            <div className="flex items-center justify-between gap-2 text-sm">
              <label className="flex items-center gap-2 text-slate-600">
                Cash received
                <input
                  type="number" min="0" step="0.01" value={received}
                  onChange={(e) => setReceived(e.target.value)}
                  className="w-28 rounded border border-slate-300 px-2 py-1 text-right text-sm"
                />
              </label>
              {Number(received) > 0 && (
                <span className={change < 0 ? 'text-red-600' : 'font-semibold'}>
                  {change < 0 ? `Short ${money(-change)}` : `Change to give ${money(change)}`}
                </span>
              )}
            </div>
          )}
        </>
      )}
    </div>
  );

  return { rows: apiRows, error, view };
}

// Payment lines for an invoice view or print. Old bills have no payments recorded.
export function PaymentLines({ payments, className = '' }) {
  if (!payments?.length) return <div className={className}>Payment not recorded</div>;
  return (
    <div className={className}>
      {payments.map((p, i) => (
        <div key={i} className="flex justify-between gap-2">
          <span>{modeName(p.mode)}{p.reference ? ` (${p.reference})` : ''}</span>
          <span>{money(p.amount)}</span>
        </div>
      ))}
    </div>
  );
}
