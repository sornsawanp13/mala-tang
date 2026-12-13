import {createClient} from 'npm:@supabase/supabase-js@2.90.0';

const preview = 'https://test-order-system.mala-tang.pages.dev';
const headers = {'Access-Control-Allow-Origin':preview,'Access-Control-Allow-Headers':'authorization,apikey,content-type,x-client-info',
  'Access-Control-Allow-Methods':'POST,OPTIONS','Cache-Control':'no-store','Content-Type':'application/json','Vary':'Origin'};
const reply = (status:number,message:string) => new Response(JSON.stringify({success:status===200,message}),{status,headers});
Deno.serve(async req=>{
  if(req.headers.get('origin')!==preview) return reply(403,'แหล่งที่มาของคำขอไม่ถูกต้อง');
  if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
  if(req.method!=='POST')return reply(405,'ใช้ POST เท่านั้น');
  const url=Deno.env.get('SUPABASE_URL');
  const token=req.headers.get('authorization')?.match(/^Bearer (\S+)$/i)?.[1];
  if(!token||url!=='https://wtmzmlwoislumwxrffuj.supabase.co')return reply(401,'กรุณาเข้าสู่ระบบทดสอบ');
  try{
    const admin=createClient(url,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,{auth:{persistSession:false,autoRefreshToken:false}});
    const {data:{user},error}=await admin.auth.getUser(token);
    if(error||!user)return reply(401,'กรุณาเข้าสู่ระบบใหม่');
    // The caller's RPC also checks session expiry and staff revocations.
    const caller=createClient(url,Deno.env.get('SUPABASE_ANON_KEY')!,{
      global:{headers:{Authorization:'Bearer '+token}},
      auth:{persistSession:false,autoRefreshToken:false}
    });
    const {data:account,error:readError}=await caller.rpc('get_my_staff_account');
    if(readError)return reply(503,'ตรวจสอบสิทธิ์ไม่ได้');
    if(!account?.is_active||account.user_id!==user.id)return reply(403,'ไม่มีสิทธิ์');
    const body=await req.json();
    if(typeof body.password!=='string'||body.password.length<10||new TextEncoder().encode(body.password).length>72)
      return reply(400,'รหัสผ่านต้องมีอย่างน้อย 10 ตัวอักษร และไม่เกิน 72 ไบต์');
    if(body.action==='change'){
      if(account.role!=='staff'||!account.must_change_password)return reply(403,'บัญชีนี้ไม่ได้รอเปลี่ยนรหัสผ่าน');
      const result=await fetch(url+'/auth/v1/user',{method:'PUT',headers:{apikey:Deno.env.get('SUPABASE_ANON_KEY')!,
        Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({password:body.password})});
      if(!result.ok)return reply(400,'กรุณาใช้รหัสผ่านใหม่ที่ต่างจากเดิม หรือลองเข้าสู่ระบบใหม่');
      const finished=await admin.rpc('finish_staff_password_change',{p_user_id:user.id});
      if(finished.error||!finished.data)return reply(409,'บันทึกรหัสผ่านแล้ว กรุณาเข้าสู่ระบบด้วยรหัสใหม่เพื่อตรวจสอบสถานะ');
      return reply(200,'เปลี่ยนรหัสผ่านแล้ว');
    }
    if(body.action!=='create'||account.role!=='owner'||account.must_change_password)return reply(403,'เฉพาะเจ้าของร้าน');
    const username=String(body.username??'').trim().toLowerCase(),display=String(body.display_name??'').trim();
    if(!/^[a-z0-9_.-]{3,30}$/.test(username)||!display||display.length>100)return reply(400,'ตรวจสอบชื่อผู้ใช้และชื่อพนักงาน');
    const created=await admin.auth.admin.createUser({email:username+'@staff.invalid',password:body.password,email_confirm:true,
      app_metadata:{shop_staff:{owner_id:user.id,username,display_name:display,permissions:body.permissions}}});
    if(created.error)return reply(400,'สร้างบัญชีไม่ได้ กรุณาตรวจสอบชื่อซ้ำ สิทธิ์ และรหัสผ่าน');
    return reply(200,'สร้างบัญชีแล้ว · '+username+'@staff.invalid');
  }catch{return reply(400,'ดำเนินการไม่ได้ กรุณาตรวจสอบข้อมูลและลองใหม่');}
});
