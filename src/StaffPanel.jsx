import React, {useEffect, useState} from 'react';

export default function StaffPanel({db}) {
  const [accounts, setAccounts] = useState([]);
  const [choices, setChoices] = useState([]);
  const [events, setEvents] = useState([]);
  const [edit, setEdit] = useState(null);
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState('');

  async function reload() {
    const [staff, catalog, logs] = await Promise.all([
      db.rpc('list_staff_accounts'),
      db.from('staff_permission_catalog').select('permission_key,permission_name,permission_group').order('permission_group'),
      db.from('staff_activity_logs').select('id,action,created_at,actor_username,reason').order('created_at',{ascending:false}).limit(50)
    ]);
    for (const result of [staff,catalog,logs]) if (result.error) throw result.error;
    setAccounts(staff.data || []);
    setChoices(catalog.data || []);
    setEvents(logs.data || []);
  }
  useEffect(()=>{reload().catch(error=>setNotice(error.message));},[db]);

  async function save(event,remove=false) {
    event.preventDefault();
    if (busy || !edit || edit.role !== 'staff') return;
    if (remove && (!reason.trim() || !window.confirm('นำพนักงานออกและเก็บประวัติเดิมไว้?'))) return;
    setBusy(true);
    setNotice('');
    try {
      const result = remove
        ? await db.rpc('remove_staff_account',{p_user_id:edit.user_id,p_reason:reason.trim()})
        : await db.rpc('update_staff_account',{p_user_id:edit.user_id,p_username:edit.username.trim(),
            p_display_name:edit.display_name.trim(),p_permissions:edit.permissions,p_is_active:edit.is_active});
      if (result.error || result.data !== true) throw result.error || Error('ยังไม่ได้บันทึก');
      setEdit(null);
      await reload();
      setNotice('บันทึกแล้ว');
    } catch(error) { setNotice(error.message); } finally { setBusy(false); }
  }
  return <section className="panel"><h2>พนักงานและสิทธิ์</h2>
    <p role="status">{notice}</p>
    {accounts.map(a=><div className="line" key={a.user_id}><span>{a.display_name || a.username} · {a.role==='owner'?'เจ้าของร้าน':a.is_active?'ใช้งาน':'ระงับ'}</span>
      {a.role==='staff'&&<button disabled={busy} onClick={()=>{setReason('');setEdit({...a,originalUsername:a.username,permissions:{...a.permissions}});}}>แก้ไขสิทธิ์</button>}</div>)}
    {edit&&<form className="panel" onSubmit={save}><label>ชื่อพนักงาน<input required maxLength={100} value={edit.display_name||''} onChange={e=>setEdit({...edit,display_name:e.target.value})}/></label>
      <label>ชื่อผู้ใช้ (3–30 ตัว ใช้อักษรอังกฤษ ตัวเลข จุด ขีด หรือขีดล่าง)<input required pattern={edit.username===edit.originalUsername ? undefined : "[a-zA-Z0-9_.\\-]{3,30}"} value={edit.username||''} onChange={e=>setEdit({...edit,username:e.target.value})}/></label>
      {choices.map(c=><label key={c.permission_key}><input type="checkbox" checked={edit.permissions[c.permission_key]===true} onChange={e=>setEdit({...edit,permissions:{...edit.permissions,[c.permission_key]:e.target.checked}})}/> {c.permission_name}</label>)}
      <label><input type="checkbox" checked={edit.is_active} onChange={e=>setEdit({...edit,is_active:e.target.checked})}/> เปิดใช้งานบัญชี</label>
      <button disabled={busy}>บันทึกสิทธิ์</button><button type="button" disabled={busy} onClick={()=>setEdit(null)}>ปิด</button>
      <label>เหตุผลที่นำพนักงานออก<input value={reason} onChange={e=>setReason(e.target.value)}/></label>
      <button type="button" disabled={busy||!reason.trim()} onClick={e=>save(e,true)}>นำพนักงานออก</button></form>}
    <h3>ประวัติล่าสุด</h3>{events.map(e=><p key={e.id}>{new Date(e.created_at).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})} · {e.actor_username||'ระบบ'} · {e.action} {e.reason}</p>)}
  </section>;
}
