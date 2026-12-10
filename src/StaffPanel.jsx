import React, {useEffect, useState} from 'react';

async function submitStaffAction(db,body){
  const {data,error}=await db.functions.invoke('staff-accounts',{body});
  if(error){
    const detail=await error.context?.json?.().catch(()=>null);
    throw new Error(detail?.message||'ติดต่อระบบบัญชีพนักงานไม่ได้');
  }
  if(!data?.success)throw new Error(data?.message||'บันทึกไม่สำเร็จ');
  return data.message;
}

export function FirstStaffPassword({db,onLogout}){
  const [busy,setBusy]=useState(false),[message,setMessage]=useState('');
  async function change(event){
    event.preventDefault();
    if(busy)return;
    const form=event.currentTarget,fields=new FormData(form);
    if(fields.get('password')!==fields.get('confirm'))return setMessage('รหัสผ่านทั้งสองช่องต้องตรงกัน');
    setBusy(true);
    try{
      setMessage(await submitStaffAction(db,{action:'change',password:fields.get('password')}));
      form.reset();
      window.dispatchEvent(new Event('focus'));
    }catch(error){setMessage(error.message);}finally{setBusy(false);}
  }
  return <form className="panel login" onSubmit={change}><h2>ตั้งรหัสผ่านของพนักงาน</h2>
    <label>รหัสผ่านใหม่<input name="password" type="password" autoComplete="new-password" required minLength={10}/></label>
    <label>ยืนยันรหัสผ่านใหม่<input name="confirm" type="password" autoComplete="new-password" required minLength={10}/></label>
    <button disabled={busy}>บันทึกรหัสผ่านใหม่</button><button type="button" onClick={onLogout}>ออกจากระบบ</button>
    <p role="status">{message}</p></form>;
}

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
      db.from('staff_activity_logs').select('id,action,created_at,actor_user_id,actor_username,reason').order('created_at',{ascending:false}).limit(50)
    ]);
    for (const result of [staff,catalog,logs]) if (result.error) throw result.error;
    setAccounts(staff.data || []);
    setChoices(catalog.data || []);
    const names = new Map((staff.data || []).map(account => [account.user_id, account.display_name || account.username]));
    setEvents((logs.data || []).map(event => ({
      ...event,
      actorLabel: event.actor_username || names.get(event.actor_user_id) || event.actor_user_id || 'ระบบ'
    })));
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
  async function create(event){
    event.preventDefault();
    if(busy)return;
    const form=event.currentTarget,fields=new FormData(form);
    setBusy(true);
    try{
      const message=await submitStaffAction(db,{action:'create',username:fields.get('username'),display_name:fields.get('display'),
        password:fields.get('temporary'),permissions:Object.fromEntries(fields.getAll('permission').map(key=>[key,true]))});
      form.reset();
      await reload();
      setNotice(message);
    }catch(error){setNotice(error.message);}finally{setBusy(false);}
  }
  return <section className="panel"><h2>พนักงานและสิทธิ์</h2>
    <p role="status">{notice}</p>
    <details><summary>เพิ่มบัญชีพนักงาน</summary><form onSubmit={create}>
      <label>ชื่อผู้ใช้ใหม่<input name="username" required minLength={3} maxLength={30} pattern={"[a-zA-Z0-9_.\\-]{3,30}"}/></label>
      <p>อีเมลเข้าสู่ระบบคือชื่อผู้ใช้ตอนสร้างตามด้วย @staff.invalid</p>
      <label>ชื่อที่แสดงบนใบเสร็จ<input name="display" required maxLength={100}/></label>
      <label>รหัสผ่านชั่วคราว<input name="temporary" type="password" required minLength={10} autoComplete="new-password"/></label>
      <fieldset><legend>สิทธิ์พนักงาน</legend>{choices.map(c=><label key={c.permission_key}><input name="permission" type="checkbox" value={c.permission_key}/>{c.permission_name}</label>)}</fieldset>
      <button disabled={busy}>สร้างบัญชีพนักงาน</button></form></details>
    {accounts.map(a=><div className="line" key={a.user_id}><span>{a.display_name || a.username} · {a.role==='owner'?'เจ้าของร้าน':a.is_active?'ใช้งาน':'ระงับ'}</span>
      {a.role==='staff'&&<button disabled={busy} onClick={()=>{setReason('');setEdit({...a,originalUsername:a.username,permissions:{...a.permissions}});}}>แก้ไขสิทธิ์</button>}</div>)}
    {edit&&<form className="panel" onSubmit={save}><label>ชื่อพนักงาน<input required maxLength={100} value={edit.display_name||''} onChange={e=>setEdit({...edit,display_name:e.target.value})}/></label>
      <label>ชื่อผู้ใช้ (3–30 ตัว ใช้อักษรอังกฤษ ตัวเลข จุด ขีด หรือขีดล่าง)<input required pattern={edit.username===edit.originalUsername ? undefined : "[a-zA-Z0-9_.\\-]{3,30}"} value={edit.username||''} onChange={e=>setEdit({...edit,username:e.target.value})}/></label>
      {choices.map(c=><label key={c.permission_key}><input type="checkbox" checked={edit.permissions[c.permission_key]===true} onChange={e=>setEdit({...edit,permissions:{...edit.permissions,[c.permission_key]:e.target.checked}})}/> {c.permission_name}</label>)}
      <label><input type="checkbox" checked={edit.is_active} onChange={e=>setEdit({...edit,is_active:e.target.checked})}/> เปิดใช้งานบัญชี</label>
      <button disabled={busy}>บันทึกสิทธิ์</button><button type="button" disabled={busy} onClick={()=>setEdit(null)}>ปิด</button>
      <label>เหตุผลที่นำพนักงานออก<input value={reason} onChange={e=>setReason(e.target.value)}/></label>
      <button type="button" disabled={busy||!reason.trim()} onClick={e=>save(e,true)}>นำพนักงานออก</button></form>}
    <h3>ประวัติล่าสุด</h3>{events.map(e=><p key={e.id}>{new Date(e.created_at).toLocaleString('th-TH',{timeZone:'Asia/Bangkok'})} · {e.actorLabel} · {e.action} {e.reason}</p>)}
  </section>;
}
