import { createClient } from "npm:@supabase/supabase-js@2";
const MAX_BODY=6*1024*1024,MAX_FILE=5*1024*1024,BUCKET="chat-images";
function allowedOrigin(o:string){return o==="https://mala-tang.pages.dev"||/^https:\/\/[a-z0-9-]+\.mala-tang\.pages\.dev$/.test(o);}
function reply(d:Record<string,unknown>,s:number,o:string){return new Response(JSON.stringify(d),{status:s,headers:{"Content-Type":"application/json; charset=utf-8","Cache-Control":"no-store","Access-Control-Allow-Origin":o,"Access-Control-Allow-Methods":"POST, OPTIONS","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Vary":"Origin"}});}
async function readLimited(r:Request){const len=Number(r.headers.get("content-length")||0);if(len>MAX_BODY)throw Error("TOO_LARGE");const reader=r.body?.getReader();if(!reader)throw Error("EMPTY");const chunks:Uint8Array[]=[];let n=0;while(true){const x=await reader.read();if(x.done)break;n+=x.value.byteLength;if(n>MAX_BODY){await reader.cancel();throw Error("TOO_LARGE");}chunks.push(x.value);}const b=new Uint8Array(n);let p=0;for(const x of chunks){b.set(x,p);p+=x.length;}return b;}
function validImage(t:string,b:Uint8Array){if(t==="image/jpeg")return b[0]===255&&b[1]===216&&b[2]===255;if(t==="image/png")return b[0]===137&&b[1]===80&&b[2]===78&&b[3]===71&&b[4]===13&&b[5]===10&&b[6]===26&&b[7]===10;if(t==="image/webp")return String.fromCharCode(...b.slice(0,4))==="RIFF"&&String.fromCharCode(...b.slice(8,12))==="WEBP";return false;}
async function sha256(s:string){const d=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(s));return Array.from(new Uint8Array(d),b=>b.toString(16).padStart(2,"0")).join("");}
async function rateKey(ip:string){const salt=Deno.env.get("RATE_LIMIT_SALT");if(!salt||salt.length<32)throw Error("RATE_CONFIG");return sha256(salt+":"+ip);}
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("origin")||"";if(!allowedOrigin(origin))return new Response(JSON.stringify({error:"Origin not allowed"}),{status:403});
 if(req.method==="OPTIONS")return reply({ok:true},200,origin);if(req.method!=="POST")return reply({error:"Method not allowed"},405,origin);
 if(!(req.headers.get("content-type")||"").toLowerCase().startsWith("multipart/form-data;"))return reply({error:"Invalid content type"},415,origin);
 try{
  const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");if(!url||!key)return reply({error:"Server configuration error"},500,origin);
  const admin=createClient(url,key,{auth:{autoRefreshToken:false,persistSession:false}});
  const ip=req.headers.get("cf-connecting-ip");if(!ip)return reply({error:"Request verification unavailable"},503,origin);
  const limiter=await admin.rpc("check_order_rate_limit",{p_client_key:await rateKey(ip)});if(limiter.error||limiter.data!==true)return reply({error:"ส่งข้อความบ่อยเกินไป กรุณาลองใหม่"},429,origin);
  const bytes=await readLimited(req),boundary=req.headers.get("content-type")!;
  const form=await new Request(req.url,{method:"POST",headers:{"content-type":boundary},body:bytes}).formData();
  const orderId=form.get("order_id"),token=form.get("tracking_token"),raw=form.get("message"),files=form.getAll("file");
  if(typeof orderId!=="string"||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(orderId)||typeof token!=="string"||!/^[a-f0-9]{64}$/.test(token)||files.length!==1||!(files[0] instanceof File))return reply({error:"ข้อมูลภาพแชทไม่ถูกต้อง"},400,origin);
  const message=typeof raw==="string"?raw.trim():"";if(message.length>1000)return reply({error:"ข้อความยาวเกิน 1000 ตัวอักษร"},400,origin);
  const tracked=await admin.rpc("track_order",{p_order_id:orderId,p_tracking_token:token});if(tracked.error||tracked.data?.order_id!==orderId)return reply({error:"รหัสติดตามไม่ถูกต้อง"},403,origin);
  const [{data:settings,error:se},{data:order,error:oe},{data:features,error:fe}]=await Promise.all([
   admin.from("shop_settings").select("chat_enabled,chat_after_close_hours").eq("id",1).maybeSingle(),
   admin.from("orders").select("order_status,delivery_completed_at,completed_at,cancelled_at,created_at").eq("id",orderId).maybeSingle(),
   admin.from("sales_configuration").select("chat_images").eq("id",1).single()
  ]);
  if(fe||features?.chat_images!==true)return reply({error:"ร้านปิดการส่งภาพในแชท"},403,origin);
  if(se||oe||!settings?.chat_enabled||!order)return reply({error:"ร้านปิดแชทหรือไม่พบออเดอร์"},403,origin);
  if(["completed","cancelled"].includes(order.order_status)){const closed=order.delivery_completed_at||order.completed_at||order.cancelled_at||order.created_at;if(Date.now()-new Date(closed).getTime()>Number(settings.chat_after_close_hours??48)*3600000)return reply({error:"หมดเวลาแชทของออเดอร์นี้แล้ว"},403,origin);}
  const file=files[0],image=new Uint8Array(await file.arrayBuffer());if(file.size<1||file.size>MAX_FILE)return reply({error:"รูปต้องมีขนาดไม่เกิน 5 MB"},413,origin);
  if(!["image/jpeg","image/png","image/webp"].includes(file.type)||!validImage(file.type,image))return reply({error:"รองรับเฉพาะรูป JPG, PNG หรือ WebP"},415,origin);
  const ext=file.type==="image/jpeg"?"jpg":file.type==="image/png"?"png":"webp",path=orderId+"/"+crypto.randomUUID()+"."+ext;
  const upload=await admin.storage.from(BUCKET).upload(path,new Blob([image],{type:file.type}),{contentType:file.type,upsert:false});
  if(upload.error)return reply({error:"บันทึกรูปไม่สำเร็จ"},500,origin);
  const saved=await admin.rpc("send_customer_chat_image",{p_order_id:orderId,p_tracking_token:token,p_message:message||null,p_image_path:path});
  if(saved.error||saved.data!==true){await admin.storage.from(BUCKET).remove([path]);return reply({error:saved.error?.message||"ส่งรูปไม่สำเร็จ"},403,origin);}
  return reply({success:true},200,origin);
 }catch(e){const m=e instanceof Error?e.message:"";if(m==="TOO_LARGE")return reply({error:"คำขอใหญ่เกินกำหนด"},413,origin);if(m==="EMPTY")return reply({error:"ไม่พบข้อมูล"},400,origin);return reply({error:"ส่งรูปแชทไม่สำเร็จ"},500,origin);}
});

