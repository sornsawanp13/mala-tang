import { createClient } from "npm:@supabase/supabase-js@2";
const MAX_BODY=8192;
function allowedOrigin(o:string){return o==="https://mala-tang.pages.dev"||/^https:\/\/[a-z0-9-]+\.mala-tang\.pages\.dev$/.test(o);}
function reply(d:Record<string,unknown>,s:number,o:string){return new Response(JSON.stringify(d),{status:s,headers:{"Content-Type":"application/json; charset=utf-8","Cache-Control":"no-store","Access-Control-Allow-Origin":o,"Access-Control-Allow-Methods":"POST, OPTIONS","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Vary":"Origin"}});}
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("origin")||"";if(!allowedOrigin(origin))return new Response(JSON.stringify({error:"Origin not allowed"}),{status:403});
 if(req.method==="OPTIONS")return reply({ok:true},200,origin);if(req.method!=="POST")return reply({error:"Method not allowed"},405,origin);
 try{
  if(Number(req.headers.get("content-length")||0)>MAX_BODY)return reply({error:"Request too large"},413,origin);
  const body=await req.json(),orderId=body?.order_id,messageId=body?.message_id,token=body?.tracking_token;
  if(typeof orderId!=="string"||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(orderId)||typeof messageId!=="string"||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(messageId)||typeof token!=="string"||!/^[a-f0-9]{64}$/.test(token))return reply({error:"Invalid request"},400,origin);
  const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");if(!url||!key)return reply({error:"Server configuration error"},500,origin);
  const admin=createClient(url,key,{auth:{autoRefreshToken:false,persistSession:false}});
  const tracked=await admin.rpc("track_order",{p_order_id:orderId,p_tracking_token:token});if(tracked.error||tracked.data?.order_id!==orderId)return reply({error:"Invalid tracking token"},403,origin);
  const [{data:settings},{data:order},{data:chat,error}]=await Promise.all([
   admin.from("shop_settings").select("chat_enabled,chat_after_close_hours").eq("id",1).maybeSingle(),
   admin.from("orders").select("order_status,delivery_completed_at,completed_at,cancelled_at,created_at").eq("id",orderId).maybeSingle(),
   admin.from("order_chat_messages").select("image_path").eq("id",messageId).eq("order_id",orderId).maybeSingle()
  ]);
  if(!settings?.chat_enabled||!order||error||!chat?.image_path||!chat.image_path.startsWith(orderId+"/"))return reply({error:"Image unavailable"},404,origin);
  if(["completed","cancelled"].includes(order.order_status)){const closed=order.delivery_completed_at||order.completed_at||order.cancelled_at||order.created_at;if(Date.now()-new Date(closed).getTime()>Number(settings.chat_after_close_hours||48)*3600000)return reply({error:"Image unavailable"},403,origin);}
  const signed=await admin.storage.from("chat-images").createSignedUrl(chat.image_path,300);if(signed.error||!signed.data?.signedUrl)return reply({error:"Image unavailable"},404,origin);
  return reply({signed_url:signed.data.signedUrl},200,origin);
 }catch{return reply({error:"Image unavailable"},400,origin);}
});

