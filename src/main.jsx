import React, { useEffect, useMemo, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { createClient } from '@supabase/supabase-js';
import './style.css';
import QRCode from 'qrcode';

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL;
const supabaseKey = import.meta.env.VITE_SUPABASE_ANON_KEY;

const db = supabaseUrl && supabaseKey
  ? createClient(supabaseUrl, supabaseKey)
  : null;

const emptyIngredient = {
  name: '',
  category: 'วัตถุดิบ',
  price_per_100g: '25',
  weight_options: '50,100,150,200',
  is_available: true
};

const defaultSauceSettings = {
  is_enabled: false, max_cups: 3, cup_capacity: 6,
  min_spoons: 1, max_ingredient_types: 6,
  custom_cup_price: 0, first_cup_free: false,
  free_cup_mode: 'none'
};
const allSpices=['ไม่เผ็ด','เผ็ดน้อย','เผ็ดกลาง','เผ็ดมาก'];
const blankSoup={name:'',description:'',is_available:true,sort_order:0,spice_enabled:true,spice_levels:allSpices};
const money = value => Number(value || 0).toFixed(2);
const newSauceRecipe = { name: '', description: '', price: '0', is_available: true, sort_order: '0' };
const newSauceIngredient = { name: '', description: '', price_per_spoon: '0', max_spoons: '3', is_available: true, sort_order: '0' };

function promptpayPayload(phone, amount) {
  if (!/^(0[0-9]{9}|[0-9]{13})$/.test(phone) || !Number.isFinite(Number(amount)) || Number(amount) <= 0) throw new Error('ข้อมูล QR ไม่ถูกต้อง');
  const tlv = (id, value) => id + String(value.length).padStart(2, '0') + value;
  const account = tlv('00','A000000677010111') + (phone.length===13?tlv('02',phone):tlv('01','0066'+phone.slice(1)));
  const body = '000201010212' + tlv('29',account) + '5303764' + tlv('54',Number(amount).toFixed(2)) + '5802TH6304';
  let crc = 0xffff;
  for (const c of body) {
    crc ^= c.charCodeAt(0) << 8;
    for (let i=0;i<8;i++) crc = ((crc << 1) ^ ((crc & 0x8000) ? 0x1021 : 0)) & 0xffff;
  }
  return body + crc.toString(16).toUpperCase().padStart(4,'0');
}

function App() {
  const [salesConfig,setSalesConfig]=useState(null);
  const [catalogError,setCatalogError]=useState(false);
  const [category,setCategory]=useState('all');
  const [productCart,setProductCart]=useState([]);
  const [productNotes,setProductNotes]=useState({});
  useEffect(()=>{
    if(!db)return;
    let active=true;
    async function refreshSales(){
      const {data,error}=await db.rpc('read_customer_catalog_326');
      if(active){setSalesConfig(error?null:data);setCatalogError(Boolean(error));}
    }
    refreshSales();const timer=setInterval(refreshSales,15000);
    window.addEventListener('focus',refreshSales);
    return ()=>{active=false;clearInterval(timer);window.removeEventListener('focus',refreshSales);};
  },[]);
  const [paymentChannels,setPaymentChannels]=useState(null);
  useEffect(()=>{let alive=true;async function refresh(){const {data,error}=await db.rpc('read_payment_channels');if(alive)setPaymentChannels(error?null:data);}if(!db)return;refresh();const timer=setInterval(refresh,15000);return()=>{alive=false;clearInterval(timer);};},[]);
  const [paymentMethod,setPaymentMethod] = useState('cash');
  const [fulfillment,setFulfillment]=useState('pickup');
  const [codType,setCodType]=useState('cash');
  const [codBusy,setCodBusy]=useState(false);
  async function payCod(h,retry){
    if(codBusy || uploading || pending || payment) return;
    setCodBusy(true);
    try {
      const args={p_order_id:h.id,p_tracking_token:h.token};
      if(retry){const x=await db.rpc('retry_cod_payment',args);if(x.error||x.data!==true)throw new Error(x.error?.message||'ลองใหม่ไม่ได้');}
      const {data,error}=await db.rpc('prepare_cod_payment',args);
      if(error||!data?.success)throw new Error(error?.message||'ยังไม่สามารถชำระเงินได้');
      const mode=await db.rpc('read_order_slip_mode',args); if(mode.error||!mode.data)throw Error('โหลดเงื่อนไขสลิปไม่สำเร็จ'); setSlip(null);setPayment({...data,slip_mode_snapshot:mode.data,payment_method:'cod',payment_status:'pending'});setPage('shop');
    }catch(e){setNotice(e.message);}finally{setCodBusy(false);}
  }
  async function payAccepted(h){
    if(codBusy || uploading || pending || payment) return;
    setCodBusy(true);
    try {
      const {data,error}=await db.rpc('prepare_accepted_payment',{p_order_id:h.id,p_tracking_token:h.token});
      if(error||!data?.success)throw new Error(error?.message||'ยังไม่สามารถชำระเงินได้');
      const mode=await db.rpc('read_order_slip_mode',{p_order_id:h.id,p_tracking_token:h.token}); if(mode.error||!mode.data)throw Error('โหลดเงื่อนไขสลิปไม่สำเร็จ'); setSlip(null);setPayment({...data,slip_mode_snapshot:mode.data,payment_method:'promptpay'});setPage('shop');
    }catch(e){setNotice(e.message);}finally{setCodBusy(false);}
  }
  const [payment,setPayment] = useState(null);
  const [qr,setQr] = useState('');
  const [slip,setSlip] = useState(null);
  const [uploading,setUploading] = useState(false);
  const uploadLock = React.useRef(false);
  const slipInput = React.useRef(null);
  useEffect(() => {
    let active=true;
    setQr('');
    if (payment?.payment_status === 'pending' && payment.promptpay_id && payment.upload_token) {
      Promise.resolve().then(()=>QRCode.toDataURL(promptpayPayload(payment.promptpay_id,payment.total_amount),{width:640,margin:4,errorCorrectionLevel:'M'})).then(url=>{if(active)setQr(url);}).catch(()=>{if(active)setNotice('สร้าง QR ไม่สำเร็จ กรุณาติดต่อร้าน');});
    }
    return ()=>{active=false;};
  },[payment]);
  async function uploadSlip() {
    if (!payment?.upload_token || uploadLock.current || !slip) return;
    if (!['image/jpeg','image/png','image/webp'].includes(slip.type) || !slip.size || slip.size>5*1024*1024) return setNotice('กรุณาเลือกรูป JPG PNG หรือ WEBP ไม่เกิน 5 MB');
    uploadLock.current=true; setUploading(true);
    try {
      const form=new FormData();
      form.append('order_id',payment.order_id);
      form.append('upload_token',payment.upload_token);
      form.append('file',slip);
      const {data,error}=await db.functions.invoke('upload-payment-slip',{body:form});
      if(error || !data?.success || data.payment_status!=='reviewing') throw new Error('ยังยืนยันการส่งสลิปไม่ได้ กรุณากดตรวจสอบสถานะก่อนส่งซ้ำ');
      setPayment({...payment,payment_status:'reviewing',upload_token:null,promptpay_id:null});
      sessionStorage.removeItem('mala-v5-pending'); setPending(null); setSlip(null);
      setNotice('ส่งสลิปแล้ว รอร้านตรวจสอบ');
    } catch(e){setNotice(e.message);} finally {uploadLock.current=false;setUploading(false);}
  }

  const [page, setPage] = useState('shop');
  const [history,setHistory] = useState(()=>{
    try { const h=JSON.parse(localStorage.getItem('mala-tracking-v1')||'[]'); return Array.isArray(h)?h:[]; } catch { return []; }
  });
  const [tracked,setTracked] = useState({});
  const [trackingError,setTrackingError] = useState('');
  function rememberOrder(data,token) {
    if (!data.order_id || !/^[a-f0-9]{64}$/.test(token||'')) return;
    const entry={id:data.order_id,token,number:data.order_number};
    setHistory(old=>[entry,...old.filter(x=>x.id!==entry.id)].slice(0,30));
  }
  useEffect(()=>{try {localStorage.setItem('mala-tracking-v1',JSON.stringify(history));} catch {setTrackingError('ไม่สามารถบันทึกประวัติบนอุปกรณ์นี้ได้');}},[history]);
  useEffect(()=>{
    if(page!=='tracking'||!db) return;
    let active=true,busy=false;
    async function refresh(){
      if(busy||document.hidden) return;
      busy=true;
      try {
        const results=await Promise.all(history.map(async h=>{
          const {data,error}=await db.rpc('track_customer_order_326',{p_order_id:h.id,p_tracking_token:h.token});
          return [h.id,error?{error:true}:data||{missing:true}];
        }));
        if(active)setTracked(Object.fromEntries(results));
      } catch {if(active)setTrackingError('เชื่อมต่อไม่ได้ กรุณารอสักครู่');}
      finally {busy=false;}
    }
    refresh(); const timer=setInterval(refresh,10000);
    document.addEventListener('visibilitychange',refresh);
    return ()=>{active=false;clearInterval(timer);document.removeEventListener('visibilitychange',refresh);};
  },[page,history]);

  const paymentPanel = React.useRef(null);
  useEffect(() => {
    if (page === 'shop' && payment) paymentPanel.current?.scrollIntoView({behavior:'smooth',block:'start'});
  }, [page, payment?.order_id, payment?.payment_status, qr]);
  const [ingredients, setIngredients] = useState([]);
  const [soups, setSoups] = useState([]);
  const [allSoups,setAllSoups]=useState([]);
  const [dryConfig,setDryConfig]=useState({spice_enabled:true,spice_levels:allSpices});
  const [soupForm,setSoupForm]=useState({...blankSoup});
  const [dryForm,setDryForm]=useState({spice_enabled:true,spice_levels:allSpices});
  const [menuReady,setMenuReady]=useState(false);
  const [sauceSettings, setSauceSettings] = useState(defaultSauceSettings);
  const [sauceRecipes, setSauceRecipes] = useState([]);
  const [sauceIngredients, setSauceIngredients] = useState([]);
  const [sauceCups, setSauceCups] = useState([]);
  const [recipeChoice, setRecipeChoice] = useState('');
  const [mixSpoons, setMixSpoons] = useState({});
  const [sauceError, setSauceError] = useState('');
  const [sauceEditor, setSauceEditor] = useState('recipes');
  const [sauceEditId, setSauceEditId] = useState(null);
  const [sauceForm, setSauceForm] = useState({ ...newSauceRecipe });
  const [selectedWeights, setSelectedWeights] = useState({});
  const [cart, setCart] = useState([]);
  const [bowls, setBowls] = useState([]);
  const [method, setMethod] = useState('soup');
  const [pending, setPending] = useState(() => {
    try { return JSON.parse(sessionStorage.getItem('mala-v5-pending') || 'null'); } catch { return null; }
  });
  const submitLock = React.useRef(false);
  const [soup, setSoup] = useState('');
  const [spice, setSpice] = useState('เผ็ดกลาง');
  const [session, setSession] = useState(null);
  const [isAdmin, setIsAdmin] = useState(false);
  const [checkingAdmin, setCheckingAdmin] = useState(false);
  const [adminTab, setAdminTab] = useState('orders');
  const [orders, setOrders] = useState([]);
  const [clock,setClock]=useState(Date.now());
  const [historySearch,setHistorySearch]=useState('');
  const [historyDate,setHistoryDate]=useState('');
  useEffect(()=>{const t=setInterval(()=>setClock(Date.now()),1000);return ()=>clearInterval(t);},[]);
  const closedOrder=o=>['completed','cancelled'].includes(o.order_status);
  const activeOrders=orders.filter(o=>!closedOrder(o)).sort((a,b)=>new Date(a.created_at)-new Date(b.created_at));
  const pastOrders=orders.filter(o=>closedOrder(o)&&String(o.order_number).toLowerCase().includes(historySearch.toLowerCase())&&(!historyDate||new Date(o.created_at).toLocaleDateString('en-CA',{timeZone:'Asia/Bangkok'})===historyDate));
  const elapsed=o=>{const n=Math.max(0,Math.floor((clock-new Date(o.created_at).getTime())/1000));return Number.isFinite(n)?`${Math.floor(n/60)}:${String(n%60).padStart(2,'0')}`:'-';};

  const [adminAccount, setAdminAccount] = useState(null);
  const [orderBusy, setOrderBusy] = useState(false);
  const [rejectForm,setRejectForm]=useState(null);
  const orderLock = React.useRef(false);
  const owner = adminAccount?.user_id === session?.user?.id && adminAccount?.is_active === true && adminAccount?.role === 'owner';
  const canPos = owner || (adminAccount?.user_id === session?.user?.id && adminAccount?.is_active === true && adminAccount?.role === 'staff' && String(adminAccount?.permissions?.collect_pos_payments) === 'true' && !adminAccount?.must_change_password && !adminAccount?.deleted_at);
  const canManage = owner || (adminAccount?.user_id === session?.user?.id && adminAccount?.is_active === true && adminAccount?.role === 'staff' && String(adminAccount?.permissions?.manage_orders) === 'true');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [notice, setNotice] = useState('');
  const [rejectSuccess,setRejectSuccess]=useState(null);
  const [submitting, setSubmitting] = useState(false);
  const [saving, setSaving] = useState(false);
  const [editingId, setEditingId] = useState(null);
  const [itemForm, setItemForm] = useState({
    ...emptyIngredient
  });

  async function loadMenu() {
    if (!db) return;

    const [ingredientResult, soupResult, dryResult] = await Promise.all([
      db.from('ingredients').select('*').order('name'),
      db.from('soups').select('*').order('sort_order').order('name'),
      db.from('shop_settings').select('dry_spice_enabled,dry_spice_levels').eq('id',1).single()
    ]);

    if (ingredientResult.error || soupResult.error || dryResult.error) {
      setNotice(
        ingredientResult.error?.message ||
        soupResult.error?.message || dryResult.error?.message
      );
      return;
    }

    setIngredients(ingredientResult.data || []);
    setAllSoups(soupResult.data||[]);
    const d={spice_enabled:dryResult.data.dry_spice_enabled,spice_levels:dryResult.data.dry_spice_levels};
    setDryConfig(d);setDryForm(d);setMenuReady(true);

    const activeSoups = (soupResult.data || []).filter(
      x => x.is_available !== false
    );

    setSoups(activeSoups);

    setSoup(current =>
      activeSoups.some(x => x.name === current)
        ? current
        : activeSoups[0]?.name || ''
    );
  }

  const spiceConfig=method==='dry'?dryConfig:soups.find(x=>x.name===soup);
  const spiceEnabled=spiceConfig?.spice_enabled!==false;
  const allowedSpices=spiceConfig?.spice_levels||allSpices;
  const effectiveSpice=spiceEnabled?(allowedSpices.includes(spice)?spice:allowedSpices[0]||null):null;
  function validSpice(b){const c=b.cooking_method==='dry'?dryConfig:soups.find(x=>x.name===b.soup_name);return !!c&&(c.spice_enabled===false?b.spice_level==null:(c.spice_levels||allSpices).includes(b.spice_level));}
  const invalidSpice=!menuReady||bowls.some(b=>!validSpice(b.payload))||(cart.length>0&&!validSpice({cooking_method:method,soup_name:soup,spice_level:effectiveSpice}));
  async function saveSoup(event,dry=false){
    event.preventDefault();if(!owner||saving)return;
    const f=dry?dryForm:soupForm;
    if(f.spice_enabled&&!f.spice_levels.length)return setNotice('เลือกระดับความเผ็ดอย่างน้อย 1 ระดับ');
    if(!dry&&(!f.name.trim()||!Number.isSafeInteger(Number(f.sort_order))))return setNotice('ตรวจสอบชื่อและลำดับ');
    if(!window.confirm('การบันทึกมีผลต่อฐานข้อมูลเว็บไซต์หลักด้วย ยืนยันเมื่อพร้อมใช้งานทั้งสองเว็บไซต์เท่านั้น'))return;
    setSaving(true);try{
      const p={spice_enabled:f.spice_enabled,spice_levels:f.spice_levels};
      const q=dry?db.from('shop_settings').update({dry_spice_enabled:p.spice_enabled,dry_spice_levels:p.spice_levels}).eq('id',1):f.id?db.from('soups').update({...p,name:f.name.trim(),description:f.description||null,is_available:f.is_available,sort_order:Number(f.sort_order)}).eq('id',f.id):db.from('soups').insert({...p,name:f.name.trim(),description:f.description||null,is_available:f.is_available,sort_order:Number(f.sort_order)});
      const {data,error}=await q.select();if(error||!data?.length)throw new Error(error?.message||'ไม่มีสิทธิ์');await loadMenu();setSoupForm({...blankSoup});setNotice('บันทึกสำเร็จ');
    }catch(e){setNotice(e.message);}finally{setSaving(false);}
  }
  async function deleteSoup(item){if(!owner||saving||!window.confirm('ลบน้ำซุป '+item.name+' จากฐานข้อมูลทั้งสองเว็บไซต์?'))return;setSaving(true);try{const {data,error}=await db.from('soups').delete().eq('id',item.id).select();if(error||!data?.length)throw new Error(error?.message||'ไม่มีสิทธิ์');await loadMenu();setSoupForm({...blankSoup});setNotice('ลบแล้ว');}catch(e){setNotice(e.message);}finally{setSaving(false);}}
  function spiceFields(f,set){return <><label><input type="checkbox" checked={f.spice_enabled} onChange={e=>set(o=>({...o,spice_enabled:e.target.checked}))}/> เปิดให้เลือกความเผ็ด</label>{f.spice_enabled&&allSpices.map(l=><label key={l}><input type="checkbox" checked={f.spice_levels.includes(l)} onChange={e=>set(o=>({...o,spice_levels:allSpices.filter(x=>x===l?e.target.checked:o.spice_levels.includes(x))}))}/> {l}</label>)}</>;}
  async function loadSauces() {
    if (!db) return;
    const [settings, recipes, components] = await Promise.all([
      db.from('sauce_settings').select('*').eq('id', 1).maybeSingle(),
      db.from('sauce_recipes').select('*').order('sort_order').order('id'),
      db.from('sauce_ingredients').select('*').order('sort_order').order('id')
    ]);
    if (settings.error || recipes.error || components.error) {
      setSauceError(settings.error?.message || recipes.error?.message || components.error?.message);
      return;
    }
    setSauceError('');
    setSauceSettings(settings.data || defaultSauceSettings);
    setSauceRecipes(recipes.data || []);
    setSauceIngredients(components.data || []);
  }

  useEffect(() => {
    if (!db) return;

    loadMenu();
    loadSauces();

    db.auth.getSession().then(({ data }) => {
      setSession(data.session);
    });

    const { data: authListener } =
      db.auth.onAuthStateChange((_event, nextSession) => {
        setSession(nextSession);
      });

    return () => {
      authListener.subscription.unsubscribe();
    };
  }, []);

  useEffect(() => {
    let cancelled = false;

    async function checkAdmin() {
      setIsAdmin(false);
      setAdminAccount(null);

      if (!db || !session?.user?.id) {
        setCheckingAdmin(false);
        return;
      }

      setCheckingAdmin(true);

      const { data, error } = await db
        .from('admin_users')
        .select('*')
        .eq('user_id', session.user.id)
        .limit(1);

      if (!cancelled) {
        const account = !error && data?.[0]?.is_active === true ? data[0] : null;
        setAdminAccount(account);
        setIsAdmin(Boolean(account));
        setCheckingAdmin(false);

        if (error) {
          setNotice(
            'ตรวจสอบสิทธิ์ผู้ดูแลไม่ได้: ' +
            error.message
          );
        }
      }
    }

    checkAdmin();

    return () => {
      cancelled = true;
    };
  }, [session?.user?.id]);

  const totalWeight = cart.reduce(
    (sum, item) => sum + item.grams,
    0
  );

  const totalPrice = cart.reduce(
    (sum, item) => sum + item.price,
    0
  );

  const catalog = salesConfig?.products || [];
  const productsEnabled = salesConfig?.product_sales && (salesConfig.product_only || salesConfig.mixed_sales);
  const productLines = productCart.map(line => ({
    ...line, product: catalog.find(product => product.id === line.product.id) || line.product
  }));
  const hasBowls = Boolean(cart.length || bowls.length);
  const hasProducts = productLines.length > 0;
  const formatAllowed = (!hasBowls || salesConfig?.weighted_sales) &&
    (!hasProducts || (productsEnabled && (hasBowls ? salesConfig.mixed_sales : salesConfig.product_only)));
  const productCount = productLines.reduce((sum, line) => sum + line.quantity, 0);
  const cartCount = cart.length + bowls.length + productCount;
  const productTotal = productLines.reduce((sum, line) => sum + Math.round(Number(line.product.price) * 100) * line.quantity, 0) / 100;

  const productCategories = [
    ...(salesConfig?.categories || []),
    ...(catalog.some(product => !product.category_id) ? [{id:'uncategorized',name:'สินค้าอื่น ๆ'}] : [])
  ];
  const visibleProductGroups = productCategories
    .filter(group => category === 'all' || group.id === category)
    .map(group => ({
      ...group,
      products: catalog.filter(product => (product.category_id || 'uncategorized') === group.id)
    }))
    .filter(group => group.products.length);

  function productQuantity(lines, productId) {
    return lines.reduce((total,line) => total + (line.product.id === productId ? line.quantity : 0), 0);
  }

  function changeProduct(product, delta, note, lineId) {
    const newId = delta > 0 ? crypto.randomUUID() : null;
    setProductCart(current => {
      const line = current.find(item => lineId ? item.id === lineId :
        item.product.id === product.id && item.note.trim() === note.trim());
      if (delta > 0 && (product.sold_out || productQuantity(current, product.id) >= 99 ||
        (!line && current.length >= 40))) return current;
      if (!line) return delta > 0 ? [...current, {id:newId,product,quantity:1,note:note.trim()}] : current;
      if (line.quantity + delta <= 0) return current.filter(item => item.id !== line.id);
      return current.map(item => item.id === line.id ? {...item,quantity:item.quantity + delta} : item);
    });
  }

  function updateProductNote(id, note) {
    setProductCart(current => current.map(line => line.id === id ? {...line,note} : line));
  }

  function finishProductNote(id) {
    setProductCart(current => {
      const line = current.find(item => item.id === id);
      if (!line) return current;
      const note = line.note.trim();
      const matching = current.find(item => item.id !== id && item.product.id === line.product.id && item.note.trim() === note);
      if (!matching) return current.map(item => item.id === id ? {...item,note} : item);
      return current.filter(item => item.id !== matching.id)
        .map(item => item.id === id ? {...item,note,quantity:item.quantity + matching.quantity} : item);
    });
  }
  const sauceEnabled = sauceSettings.is_enabled === true;
  const availableRecipes = sauceRecipes.filter(x => x.is_available !== false);
  const availableSauceIngredients = sauceIngredients.filter(x => x.is_available !== false);
  const maxCups = Math.min(20, Math.max(0, Number(sauceSettings.max_cups) || 0));

  function priceSauceCup(cup, index, offset = bowls.reduce((n,b)=>n+b.payload.sauces.length,0)) {
    if (Array.isArray(sauceSettings.cup_prices)) return Number(sauceSettings.cup_prices[offset+index] || 0);
    let price = 0;
    if (cup.type === 'recipe') {
      const recipe = sauceRecipes.find(x => String(x.id) === String(cup.recipe_id));
      price = Number(recipe?.price || 0);
    } else {
      price = Number(sauceSettings.custom_cup_price || 0);
      for (const part of cup.ingredients || []) {
        const ingredient = sauceIngredients.find(x => String(x.id) === String(part.ingredient_id));
        price += Number(ingredient?.price_per_spoon || 0) * Number(part.spoons);
      }
    }
    if (index + offset === 0) {
      const mode = sauceSettings.free_cup_mode;
      if (mode === 'full_cup' || (mode === 'recipe_only' && cup.type === 'recipe')) return 0;
      if (mode === 'base_only' && cup.type === 'custom') {
        return Math.max(0, price - Number(sauceSettings.custom_cup_price || 0));
      }
    }
    return Math.round(price * 100) / 100;
  }

  const sauceTotal = sauceCups.reduce((sum, cup, index) => sum + priceSauceCup(cup, index), 0);
  const savedWeight = bowls.reduce((n,b) => n+b.weight,0);
  let cupOffset=0;
  const bowlPrices=bowls.map(b=>{const offset=cupOffset;cupOffset+=b.payload.sauces.length;return b.foodPrice+b.payload.sauces.reduce((n,c,i)=>n+priceSauceCup(c,i,offset),0);});
  const savedPrice = bowlPrices.reduce((n,p)=>n+p,0);
  function validCup(c) {
    if (!sauceEnabled) return false;
    if(c.type==='recipe') return availableRecipes.some(x=>String(x.id)===String(c.recipe_id));
    if(c.type!=='custom') return false;
    const parts=c.ingredients||[], total=parts.reduce((n,p)=>n+Number(p.spoons),0);
    return parts.length>0 && parts.length<=Number(sauceSettings.max_ingredient_types) && total>=Number(sauceSettings.min_spoons) && total<=Number(sauceSettings.cup_capacity) && parts.every(p=>availableSauceIngredients.some(x=>String(x.id)===String(p.ingredient_id)&&Number(p.spoons)>0&&Number(p.spoons)<=Number(x.max_spoons)));
  }
  const invalidSauces=[...bowls.flatMap(b=>b.payload.sauces),...sauceCups].some(c=>!validCup(c)) || cupOffset+sauceCups.length>maxCups;
  function updateCup(key,patch){setSauceCups(old=>old.map(c=>c.key===key?{...c,...patch}:c));}
  function changeSpoons(c,item,delta){
    const parts=c.ingredients||[], count=Number(parts.find(p=>String(p.ingredient_id)===String(item.id))?.spoons||0), next=count+delta;
    if(next<0 || (delta>0 && (item.is_available===false || next>Number(item.max_spoons) || parts.reduce((n,p)=>n+Number(p.spoons),0)+delta>Number(sauceSettings.cup_capacity) || (!count&&parts.length>=Number(sauceSettings.max_ingredient_types)))))return;
    updateCup(c.key,{ingredients:[...parts.filter(p=>String(p.ingredient_id)!==String(item.id)),...(next>0?[{ingredient_id:item.id,spoons:next}]:[])]});
  }
  const grandTotal = savedPrice + totalPrice + sauceTotal + productTotal;
  const invalidCart = (!hasBowls && !hasProducts) || !formatAllowed ||
    (hasBowls && (invalidSpice || invalidSauces)) || cart.length > 40 ||
    (cart.length > 0 && method === 'soup' && !soup) || (!cart.length && sauceCups.length > 0);
  function currentBowl() {
    return { cooking_method: method, ...(method === 'soup' ? {soup_name:soup} : {}), spice_level:effectiveSpice,
      items:cart.map(i=>({ingredient_id:i.ingredientId,weight_grams:i.grams})),
      sauces:sauceCups.map(c=>c.type==='recipe'?{type:'recipe',recipe_id:c.recipe_id}:{type:'custom',ingredients:c.ingredients}) };
  }
  function addBowl() {
    if (invalidSpice || invalidSauces || !cart.length || cart.length>40 || (method==='soup'&&!soup) || bowls.length>=9) return;
    setBowls(old=>[...old,{key:crypto.randomUUID(),payload:currentBowl(),weight:totalWeight,foodPrice:totalPrice,price:totalPrice+sauceTotal}]);
    setCart([]); setSauceCups([]); setMixSpoons({});
  }

  function addRecipeCup() {
    if (!sauceEnabled || sauceCups.length + bowls.reduce((n,b)=>n+b.payload.sauces.length,0) >= maxCups) return setNotice('จำนวนถ้วยน้ำจิ้มเต็มแล้ว');
    const recipe = availableRecipes.find(x => String(x.id) === String(recipeChoice || availableRecipes[0]?.id));
    if (!recipe) return setNotice('กรุณาเลือกสูตรน้ำจิ้ม');
    setSauceCups(current => [...current, { key: crypto.randomUUID(), type: 'recipe', recipe_id: recipe.id, name: recipe.name }]);
    setNotice('เพิ่มน้ำจิ้มสูตรร้านแล้ว');
  }

  function addCustomCup() {
    if (!sauceEnabled || sauceCups.length + bowls.reduce((n,b)=>n+b.payload.sauces.length,0) >= maxCups) return setNotice('จำนวนถ้วยน้ำจิ้มเต็มแล้ว');
    const parts = Object.entries(mixSpoons).filter(([, spoons]) => Number(spoons) > 0).map(([ingredient_id, spoons]) => ({ ingredient_id: Number(ingredient_id), spoons: Number(spoons) }));
    const total = parts.reduce((sum, part) => sum + part.spoons, 0);
    if (!parts.length || total < Number(sauceSettings.min_spoons)) return setNotice('จำนวนช้อนยังไม่ถึงขั้นต่ำ');
    if (total > Number(sauceSettings.cup_capacity)) return setNotice('จำนวนช้อนเกินความจุถ้วย');
    if (parts.length > Number(sauceSettings.max_ingredient_types)) return setNotice('เลือกชนิดส่วนผสมเกินกำหนด');
    if (parts.some(part => {
      const ingredient = availableSauceIngredients.find(x => Number(x.id) === part.ingredient_id);
      return !ingredient || !Number.isFinite(part.spoons) || part.spoons > Number(ingredient.max_spoons);
    })) return setNotice('จำนวนช้อนของส่วนผสมไม่ถูกต้อง');
    setSauceCups(current => [...current, { key: crypto.randomUUID(), type: 'custom', ingredients: parts, name: 'น้ำจิ้มผสมเอง' }]);
    setMixSpoons({});
    setNotice('เพิ่มน้ำจิ้มผสมเองแล้ว');
  }

  function sauceCupLabel(cup) {
    if (!cup.type) return 'ยังไม่ได้เลือก';
    if (cup.type === 'recipe') return cup.name || 'ยังไม่ได้เลือกสูตร';
    return 'ผสมเอง: ' + (cup.ingredients || []).map(part => {
      const item = sauceIngredients.find(x => String(x.id) === String(part.ingredient_id));
      return `${item?.name || 'ส่วนผสม'} ${part.spoons} ช้อน`;
    }).join(', ');
  }

  async function saveSauceSettings(event) {
    event.preventDefault();
    if (!isAdmin || saving || !db) return;
    const s = sauceSettings;
    if (!owner) return;
    if (Array.isArray(s.cup_prices) && !window.confirm("การเปิดใช้ราคาใหม่มีผลกับฐานข้อมูลเว็บไซต์หลักด้วย ยืนยันเฉพาะเมื่อเว็บไซต์หลักรองรับแล้ว?")) return;
    const payload = {
      id: 1, is_enabled: Boolean(s.is_enabled),
      cup_prices: Array.isArray(s.cup_prices) ? s.cup_prices.map(Number) : null,
      max_cups: Number(s.max_cups), cup_capacity: Number(s.cup_capacity),
      min_spoons: Number(s.min_spoons), max_ingredient_types: Number(s.max_ingredient_types),
      custom_cup_price: Number(s.custom_cup_price),
      first_cup_free: Boolean(s.first_cup_free), free_cup_mode: s.free_cup_mode
    };
    if ((payload.cup_prices !== null && (payload.max_cups < 1 || payload.max_cups > 10 || payload.cup_prices.length !== payload.max_cups || s.cup_prices.some(x=>String(x).trim()==='' || !Number.isFinite(Number(x)) || Number(x)<0 || Math.abs(Number(x)*100-Math.round(Number(x)*100))>0.000001))) || !Number.isInteger(payload.max_cups) || payload.max_cups < 0 || payload.max_cups > 10 ||
        !Number.isFinite(payload.cup_capacity) || payload.cup_capacity <= 0 || payload.cup_capacity > 20 ||
        !Number.isFinite(payload.min_spoons) || payload.min_spoons < 0 || payload.min_spoons > payload.cup_capacity ||
        !Number.isInteger(payload.max_ingredient_types) || payload.max_ingredient_types < 1 ||
        !Number.isFinite(payload.custom_cup_price) || payload.custom_cup_price < 0) {
      return setNotice('กรุณาตรวจสอบค่าการตั้งค่าน้ำจิ้ม');
    }
    setSaving(true);
    const { error } = await db.from('sauce_settings').upsert(payload, { onConflict: 'id' });
    setSaving(false);
    if (error) return setNotice('บันทึกไม่สำเร็จ: ' + error.message);
    await loadSauces();
    setNotice('บันทึกการตั้งค่าน้ำจิ้มแล้ว');
  }

  function beginSauceEdit(type, item = null) {
    setSauceEditor(type);
    setSauceEditId(item?.id ?? null);
    setSauceForm(item ? { ...item } : { ...(type === 'recipes' ? newSauceRecipe : newSauceIngredient) });
  }

  async function saveSauceEntry(event) {
    event.preventDefault();
    if (!db || !isAdmin || saving) return;
    const isRecipe = sauceEditor === 'recipes';
    const table = isRecipe ? 'sauce_recipes' : 'sauce_ingredients';
    const payload = {
      name: String(sauceForm.name || '').trim(),
      description: String(sauceForm.description || '').trim() || null,
      is_available: Boolean(sauceForm.is_available),
      sort_order: Number(sauceForm.sort_order || 0),
      ...(isRecipe ? { price: Number(sauceForm.price) } : {
        price_per_spoon: Number(sauceForm.price_per_spoon), max_spoons: Number(sauceForm.max_spoons)
      })
    };
    if (!payload.name || !Number.isInteger(payload.sort_order) ||
        (isRecipe ? !Number.isFinite(payload.price) || payload.price < 0 :
          !Number.isFinite(payload.price_per_spoon) || payload.price_per_spoon < 0 ||
          !Number.isFinite(payload.max_spoons) || payload.max_spoons < 0)) {
      return setNotice('กรุณากรอกข้อมูลน้ำจิ้มให้ถูกต้อง');
    }
    setSaving(true);
    const query = sauceEditId == null
      ? db.from(table).insert(payload).select()
      : db.from(table).update(payload).eq('id', sauceEditId).select();
    const { data, error } = await query;
    setSaving(false);
    if (error || !data?.length) return setNotice('บันทึกไม่สำเร็จ: ' + (error?.message || 'ไม่มีสิทธิ์แก้ไข'));
    await loadSauces();
    beginSauceEdit(sauceEditor);
    setNotice('บันทึกข้อมูลน้ำจิ้มแล้ว');
  }

  async function toggleSauceEntry(type, item) {
    if (!db || !isAdmin || saving) return;
    setSaving(true);
    const table = type === 'recipes' ? 'sauce_recipes' : 'sauce_ingredients';
    const { data, error } = await db.from(table).update({ is_available: item.is_available === false }).eq('id', item.id).select();
    setSaving(false);
    if (error || !data?.length) return setNotice('เปลี่ยนสถานะไม่สำเร็จ: ' + (error?.message || 'ไม่มีสิทธิ์'));
    await loadSauces();
    setNotice('เปลี่ยนสถานะน้ำจิ้มแล้ว');
  }


  function getWeight(item) {
    const options = item.weight_options || [];

    return Number(
      selectedWeights[item.id] || options[0] || 0
    );
  }

  function addToCart(item) {
    if (item.is_available === false) {
      setNotice('สินค้านี้หมดแล้ว');
      return;
    }

    const weight = getWeight(item);

    if (
      !Number.isSafeInteger(weight) ||
      weight <= 0 ||
      !(item.weight_options || []).includes(weight)
    ) {
      setNotice('กรุณาเลือกน้ำหนักที่ถูกต้อง');
      return;
    }

    const price =
      weight * Number(item.price_per_100g) / 100;

    setCart(current => [
      ...current,
      {
        cartId:
          Date.now().toString() +
          '-' +
          Math.random().toString(36).slice(2),
        ingredientId: item.id,
        name: item.name,
        grams: weight,
        price
      }
    ]);

    setNotice(
      'เพิ่ม ' + item.name +
      ' ' + weight + ' กรัม ลงตะกร้าแล้ว'
    );
  }

  function removeFromCart(cartId) {
    setCart(current =>
      current.filter(item => item.cartId !== cartId)
    );
  }

  function clearCart() {
    setCart([]);
  }

  const channelAllowed=paymentChannels && (paymentMethod==='cash' || (paymentMethod==='cod'&&codType==='cash') ? paymentChannels.cash_enabled : paymentChannels.qr_enabled);
  async function submitOrder() {
    if(!pending && !channelAllowed)return setNotice('ช่องทางชำระเงินนี้ยังไม่เปิดให้บริการ');
    if (!db || submitLock.current) return;
    if (!pending && invalidCart) return;
    submitLock.current=true; setSubmitting(true);
    try {
      const payload = pending || {
        idempotency_key:crypto.randomUUID(),
        request_token:Array.from(crypto.getRandomValues(new Uint8Array(32)),b=>b.toString(16).padStart(2,'0')).join(''),
        acceptance_required:true,
        payment_method:paymentMethod,
        fulfillment_type:fulfillment,
        ...(paymentMethod==='cod'?{cod_payment_type:codType}:{}),
        bowls:[...bowls.map(b=>b.payload),...(cart.length?[currentBowl()]:[])],
        ...(hasProducts ? {products:productLines.map(({product,quantity,note})=>({product_id:product.id,quantity,note:note.trim()}))} : {})
      };
      sessionStorage.setItem('mala-v5-pending',JSON.stringify(payload)); setPending(payload);
      const endpoint = Object.hasOwn(payload, 'products') ? 'create-order-326' : 'create-order-v5';
      const {data,error}=await db.functions.invoke(endpoint,{body:payload});
      if (!error && data?.rejected) {
        sessionStorage.removeItem('mala-v5-pending');
        setPending(null);
        return setNotice(data.message);
      }
      if (!error && data?.success) {setProductCart([]);setProductNotes({});}
      if(error || !data?.success) throw new Error('ยังไม่ได้รับการยืนยัน กรุณาลองส่งคำขอเดิมอีกครั้ง');
      rememberOrder(data,data.tracking_token || payload.request_token);
      if(data.payment_method==='promptpay' && !data.waiting_for_acceptance && data.upload_token) {
        setPayment(data);
        if(data.payment_status!=='pending') {sessionStorage.removeItem('mala-v5-pending');setPending(null);}
        setCart([]);setBowls([]);setSauceCups([]);
        setNotice('ออเดอร์ '+data.order_number+' · '+money(data.total_amount)+' บาท');
        return;
      }
      sessionStorage.removeItem('mala-v5-pending'); setPending(null);
      setCart([]); setBowls([]); setSauceCups([]);
      setPage('tracking');
      if(data.waiting_for_acceptance){setNotice('ส่งออเดอร์แล้ว รอร้านตอบรับ');return;}
      setNotice('รับออเดอร์ '+data.order_number+' ยอดชำระทั้งหมด '+money(data.total_amount)+' บาท '+(data.payment_method==='cod'?'ชำระเงินปลายทางเมื่อได้รับอาหาร':'กรุณาชำระเงินสดที่ร้าน'));
    } catch(e) { setNotice(e.message); }
    finally { submitLock.current=false; setSubmitting(false); }
  }

  async function login(event) {
    event.preventDefault();

    if (!db) return;

    const { error } = await db.auth.signInWithPassword({
      email,
      password
    });

    setNotice(
      error ? error.message : 'เข้าสู่ระบบแล้ว'
    );

    setPassword('');
  }

  async function logout() {
    if (!db) return;

    const { error } = await db.auth.signOut();

    if (error) {
      setNotice(error.message);
      return;
    }

    setIsAdmin(false);
    setAdminAccount(null);
    setOrders([]);
    setNotice('ออกจากระบบแล้ว');
  }

  async function loadOrders() {
    if (!db || !session || !isAdmin) return;

    const { data, error } = await db
      .from('orders')
      .select('*,order_items(*),order_bowls(*),order_product_items(id,product_name,quantity,unit_price,note)')
      .order('created_at', { ascending: false })
      .limit(100);

    if (error) {
      setNotice(error.message);
      return;
    }

    const orderList = data || [];
    // order_sauces has its own RLS policy; show a warning if admin SELECT is denied.
    const ids = orderList.map(x => x.id);
    if (!ids.length) return setOrders([]);
    const saucesResult = await db.from('order_sauces').select('*').in('order_id', ids).order('cup_number');
    if (saucesResult.error) {
      setNotice('โหลดออเดอร์ได้ แต่โหลดน้ำจิ้มไม่ได้: ' + saucesResult.error.message);
    }
    const sauceMap = {};
    for (const cup of saucesResult.data || []) {
      (sauceMap[cup.order_id] ||= []).push(cup);
    }
    setOrders(orderList.map(x => ({ ...x, order_sauces: sauceMap[x.id] || [] })));
  }

  async function orderAction(order, action, approve) {
    if (!db || !session || !isAdmin || orderLock.current) return;
    const paymentAction = ['review_order_payment','confirm_cash_payment','confirm_cod_payment'].includes(action);
    if (paymentAction ? !owner : !canManage) return;
    if (paymentAction && !window.confirm(action === 'review_order_payment' && !approve ? 'ยืนยันปฏิเสธสลิปนี้?' : `ยืนยันว่าได้รับเงินจริง ${money(order.total_amount)} บาท สำหรับ ${order.order_number} แล้ว?`)) return;
    orderLock.current = true; setOrderBusy(true);
    try {
      const args = {p_order_id: order.id};
      if (action === 'review_order_payment') args.p_approve = approve;
      if (action === 'reject_customer_order') args.p_reason = approve;
      const {data,error} = await db.rpc(action,args);
      if (error) throw error;
      if (data !== true) throw new Error('สถานะไม่ตรงกับขั้นตอน กรุณาโหลดออเดอร์ใหม่');
      if(action==='reject_customer_order') { setRejectForm(null); setNotice(''); setRejectSuccess({number:order.order_number,reason:approve}); }
      else setNotice('อัปเดตออเดอร์สำเร็จ');
      await loadOrders();
    } catch(e) { setNotice(e.message); }
    finally { orderLock.current = false; setOrderBusy(false); }
  }

  async function openSlip(order) {
    if (!owner || !order.slip_url || orderLock.current) return;
    const tab = window.open('about:blank','_blank');
    if (!tab) return setNotice('กรุณาอนุญาตป๊อปอัปเพื่อเปิดสลิป');
    tab.opener = null;
    try {
      const {data,error} = await db.storage.from('payment-slips').createSignedUrl(order.slip_url,60);
      if (error || !data?.signedUrl) throw new Error(error?.message || 'เปิดสลิปไม่ได้');
      tab.location.replace(data.signedUrl);
    } catch(e) { tab.close(); setNotice(e.message); }
  }

  function newIngredient() {
    setEditingId(null);
    setItemForm({ ...emptyIngredient });
  }

  function editIngredient(item) {
    setEditingId(item.id);

    setItemForm({
      name: item.name || '',
      category: item.category || 'วัตถุดิบ',
      price_per_100g:
        String(item.price_per_100g ?? 25),
      weight_options:
        (item.weight_options || []).join(','),
      is_available: item.is_available !== false
    });
  }

  function changeItem(field, value) {
    setItemForm(current => ({
      ...current,
      [field]: value
    }));
  }

  async function saveIngredient(event) {
    event.preventDefault();

    if (!db || !session || !isAdmin || saving) return;

    const name = itemForm.name.trim();
    const category = itemForm.category.trim();
    const price = Number(itemForm.price_per_100g);

    const weights = itemForm.weight_options
      .split(',')
      .map(x => Number(x.trim()));

    if (!name || !category) {
      setNotice('กรุณากรอกชื่อและหมวดหมู่');
      return;
    }

    if (!Number.isFinite(price) || price <= 0) {
      setNotice('ราคาต้องมากกว่า 0 บาท');
      return;
    }

    if (
      !weights.length ||
      weights.some(x =>
        !Number.isSafeInteger(x) ||
        x <= 0 ||
        x > 10000
      )
    ) {
      setNotice(
        'น้ำหนักต้องเป็นจำนวนเต็มบวก เช่น 50,100,150'
      );
      return;
    }

    const payload = {
      name,
      category,
      price_per_100g: price,
      weight_options:
        [...new Set(weights)].sort((a, b) => a - b),
      is_available: itemForm.is_available
    };

    setSaving(true);

    try {
      const result = editingId
        ? await db
            .from('ingredients')
            .update(payload)
            .eq('id', editingId)
            .select()
        : await db
            .from('ingredients')
            .insert(payload)
            .select();

      if (result.error) throw result.error;

      if (!result.data?.length) {
        throw new Error(
          'ไม่สามารถบันทึกได้ กรุณาตรวจสอบสิทธิ์ Supabase'
        );
      }

      await loadMenu();
      newIngredient();

      setNotice('บันทึกข้อมูลวัตถุดิบสำเร็จ');
    } catch (error) {
      setNotice(
        'บันทึกไม่สำเร็จ: ' + error.message
      );
    } finally {
      setSaving(false);
    }
  }

  async function toggleIngredient(item) {
    if (!db || !session || !isAdmin || saving) return;

    setSaving(true);

    const { data, error } = await db
      .from('ingredients')
      .update({
        is_available: item.is_available === false
      })
      .eq('id', item.id)
      .select();

    setSaving(false);

    if (error || !data?.length) {
      setNotice(
        'เปลี่ยนสถานะไม่สำเร็จ: ' +
        (error?.message || 'ไม่มีสิทธิ์แก้ไข')
      );
      return;
    }

    await loadMenu();

    setNotice(
      item.is_available === false
        ? 'เปิดขายสินค้าแล้ว'
        : 'ปิดขายสินค้าแล้ว หน้าร้านจะแสดงสินค้าหมด'
    );
  }

  const groupedIngredients = useMemo(() => {
    const groups = {};

    for (const item of ingredients) {
      const category = item.category || 'วัตถุดิบ';

      if (!groups[category]) {
        groups[category] = [];
      }

      groups[category].push(item);
    }

    return groups;
  }, [ingredients]);

  return (
    <>
      <header>
        <nav>
          <b>麻辣烫 · MALA TANG</b>

          <button onClick={()=>setPage('tracking')}>ติดตามออเดอร์</button>
          <button
            onClick={() =>
              setPage(
                page === 'shop' ? 'admin' : 'shop'
              )
            }
          >
            {page === 'shop' ? 'หลังร้าน' : 'หน้าร้าน'}
          </button>
        </nav>

        <h1>หม่าล่าทั่ง</h1>
        <p>เลือกวัตถุดิบ ชั่งน้ำหนัก อร่อยตามใจ</p>
        <span className="price">
          เลือกกรัมแล้วเพิ่มใส่ตะกร้า
        </span>
      </header>

      <main>
        {!db ? (
          <section className="panel">
            <h2>ยังไม่ได้เชื่อม Supabase</h2>
            <p>กรุณาตรวจสอบ Environment Variables</p>
          </section>
        ) : page === 'tracking' ? (
          <section className="panel">
            <h2>ติดตามออเดอร์</h2>
            <button onClick={()=>setPage('shop')}>กลับหน้าสั่งอาหาร</button>
            <p>อัปเดตอัตโนมัติทุก 10 วินาที · ประวัติบนเบราว์เซอร์นี้</p>
            {trackingError && <p>{trackingError}</p>}
            {!history.length && <p>ยังไม่มีประวัติออเดอร์</p>}
            {history.map(h=>{
              const o=tracked[h.id];
              if(!o||o.error||o.missing)return <section key={h.id} className="panel"><b>{h.number}</b><p>{!o?'กำลังโหลด…':o.error?'เชื่อมต่อไม่ได้ กำลังลองใหม่':'ไม่พบออเดอร์หรือรหัสติดตามไม่ถูกต้อง'}</p></section>;
              const delivery=o.fulfillment_type==='delivery'||['delivering','out_for_delivery'].includes(o.order_status);
              const cancelled=o.order_status==='cancelled'||!!o.cancelled_at;
              const waiting=!cancelled && o.waiting_for_acceptance===true;
              const steps=[...(o.acceptance_required?[['waiting','รอตอบรับออเดอร์']]:[]),['pending',o.acceptance_required?'ร้านตอบรับออเดอร์แล้ว':'ร้านได้รับออเดอร์แล้ว'],['preparing','กำลังทำอาหาร'],['ready',delivery?'อาหารพร้อมส่ง':'อาหารพร้อมรับ'],...(delivery?[['delivering','กำลังนำส่ง'],['arrived','อาหารมาถึงแล้ว']]:[]),['completed','ออเดอร์เสร็จสิ้น']];
              const status=cancelled?'cancelled':waiting?'waiting':o.order_status==='out_for_delivery'?'delivering':o.order_status;
              const index=steps.findIndex(x=>x[0]===status);
              const payLabels={pending:'รอชำระเงิน',reviewing:'รอตรวจสอบสลิป',paid:'ชำระเงินเรียบร้อยแล้ว',rejected:'สลิปไม่ผ่านการตรวจสอบ'};
              return <section key={h.id} className="panel" style={{marginTop:16}}>
                <h3>{o.order_number}</h3><h2>{money(o.total_amount)} บาท</h2>
                <p>{({cash:'ชำระเงินสดที่ร้าน',promptpay:'ชำระผ่าน QR Code',cod:o.cod_payment_type==='promptpay'?'ชำระผ่าน QR Code ปลายทาง':'ชำระเงินสดปลายทาง'})[o.payment_method]||o.payment_method} · {status==='cancelled' && o.payment_status==='pending'?'ไม่ต้องชำระเงิน':waiting?'ยังไม่เปิดรับชำระเงิน':payLabels[o.payment_status]||o.payment_status}</p>
                {(o.products||[]).map(item=><div className="line" key={item.id}><span>{item.name} × {item.quantity}{item.note && <small className="unit-order-note">หมายเหตุ: {item.note}</small>}</span><b>{money(Number(item.unit_price)*item.quantity)} บาท</b></div>)}
                {waiting && <p>กรุณารอร้านตอบรับก่อนชำระเงิน</p>}
                {!waiting && o.accepted_at && status==='pending' && o.payment_method==='promptpay' && o.payment_status==='pending' && <button disabled={codBusy||!!pending||!!payment} onClick={()=>payAccepted(h)}>ชำระผ่าน QR Code</button>}
                {o.payment_method==='cod' && o.cod_payment_type==='promptpay' && (delivery?status==='arrived':status==='ready') && ['pending','rejected'].includes(o.payment_status) && <button disabled={codBusy||!!pending||!!payment} onClick={()=>payCod(h,o.payment_status==='rejected')}>{o.payment_status==='rejected'?'ส่งสลิปใหม่':'ชำระผ่าน QR Code ปลายทาง'}</button>}
                {cancelled && <div role="status" style={{padding:20,border:'2px solid #dc2626',borderRadius:12,textAlign:'center',background:'#fff5f5',color:'#991b1b'}}><h2>✕ ออเดอร์ถูกยกเลิก</h2><strong>{o.order_number}</strong>{o.cancelled_by==='shop' && <p>ร้านไม่สามารถรับออเดอร์ของคุณได้</p>}<p>เหตุผล: {o.cancellation_reason||'ไม่ระบุ'}</p>{o.payment_status==='pending' && <strong>ไม่ต้องชำระเงิน</strong>}</div>}
                {cancelled?null:index<0?<p>สถานะ: {status==='cancelled'?'ยกเลิกแล้ว':status}</p>:steps.map(([key,label],i)=>{
                  const done=i<index||status==='completed';
                  return <p key={key} style={{color:done?'#15803d':i===index?'#b50920':'#6b7280',fontWeight:i===index||done?700:400}}>{done?'✓':i===index?'●':'○'} {label}</p>;
                })}
              </section>;
            })}
          </section>
        ) : page === 'shop' ? (
          <>
            {pending && !payment && <section className="panel"><p>มีคำขอเดิมที่ยังไม่ได้รับการยืนยัน กรุณาส่งซ้ำก่อนสั่งใหม่</p><button disabled={submitting} onClick={submitOrder}>ส่งคำขอเดิมอีกครั้ง</button></section>}
            {!payment && !salesConfig?.weighted_sales && !productsEnabled && <section className="panel" role="status">{catalogError ? 'โหลดเมนูไม่สำเร็จ กำลังลองใหม่' : salesConfig ? 'ร้านปิดรับออเดอร์ชั่วคราว' : 'กำลังโหลดเมนู'}</section>}
            <fieldset disabled={!!pending || submitting || !!payment} style={{border:0,padding:0,minWidth:0}}>
            {(salesConfig?.weighted_sales || productsEnabled) && <nav aria-label="หมวดหมู่สินค้า" className="choices">
              <button aria-pressed={category==='all'} className={category==='all'?'active':''} onClick={()=>setCategory('all')}>ทั้งหมด</button>
              {salesConfig?.weighted_sales && <button aria-pressed={category==='mala'} className={category==='mala'?'active':''} onClick={()=>setCategory('mala')}>หม่าล่าชั่งน้ำหนัก</button>}
              {productsEnabled && productCategories.map(item=><button key={item.id} aria-pressed={category===item.id} className={category===item.id?'active':''} onClick={()=>setCategory(item.id)}>{item.name}</button>)}
            </nav>}
            {productsEnabled && category!=='mala' && <section className="unit-menu">
              <h2>สินค้าขายเป็นชิ้น</h2>
              {visibleProductGroups.map(group => <section key={group.id} className="unit-menu-group">
                <h3>{group.name}</h3>
                <div className="unit-menu-grid">
                  {group.products.map(product => {
                    const note = productNotes[product.id] || '';
                    const line = productCart.find(item => item.product.id === product.id && item.note.trim() === note.trim());
                    const quantity = line?.quantity || 0;
                    return <article className="unit-card" key={product.id}>
                      {salesConfig.show_images && product.image_url && <img className="unit-card-image" src={product.image_url} alt="" loading="lazy" onError={event=>{event.currentTarget.hidden=true;}}/>}
                      <div className="unit-card-content">
                        <h4>{product.name}</h4>
                        <p className="unit-card-price"><b>{money(product.price)} บาท</b> / {product.unit_name || 'ชิ้น'}</p>
                        <label className="unit-note-label">หมายเหตุ
                          <input aria-label={'หมายเหตุสำหรับ '+product.name} maxLength={200} value={note}
                            placeholder="เช่น ไม่ใส่น้ำแข็ง"
                            onChange={event=>{const value=event.target.value;setProductNotes(current=>({...current,[product.id]:value}));}}/>
                        </label>
                        <div className="unit-quantity">
                          <button type="button" aria-label={'ลดจำนวน '+product.name} disabled={!quantity} onClick={()=>changeProduct(product,-1,note)}>−</button>
                          <output aria-label={'จำนวน '+product.name}>{quantity}</output>
                          <button type="button" aria-label={'เพิ่มจำนวน '+product.name} disabled={product.sold_out || productQuantity(productCart,product.id)>=99 || (!line && productCart.length>=40)}
                            onClick={()=>changeProduct(product,1,note)}>+</button>
                        </div>
                        {product.sold_out && <small>สินค้าหมด</small>}
                      </div>
                    </article>;
                  })}
                </div>
              </section>)}
              {!visibleProductGroups.length && <p>ยังไม่มีสินค้าในหมวดนี้</p>}
            </section>}
            {salesConfig?.weighted_sales && (category==='all'||category==='mala') && <>
            <h2>ถ้วยที่ {bowls.length+1} · เลือกวัตถุดิบ</h2>
            <p className="sub">
              เลือกจำนวนกรัม แล้วกดเพิ่มใส่ตะกร้า
            </p>

            {Object.entries(groupedIngredients).map(
              ([category, items]) => (
                <section key={category}>
                  <h3>{category}</h3>

                  <div className="grid">
                    {items.map(item => {
                      const soldOut =
                        item.is_available === false;

                      const weight = getWeight(item);

                      const price =
                        weight *
                        Number(item.price_per_100g) /
                        100;

                      return (
                        <article
                          key={item.id}
                          style={{
                            opacity: soldOut ? 0.65 : 1
                          }}
                        >
                          <div className="emoji">
                            {soldOut ? '🚫' : salesConfig?.show_images && item.image_url ? <img src={item.image_url} alt={item.name} style={{width:'100%',maxHeight:120,objectFit:'contain'}}/> : '🥢'}
                          </div>

                          <div>
                            <strong>{item.name}</strong>

                            <small>
                              {item.price_per_100g}
                              {' บาท / 100 กรัม'}
                            </small>

                            {soldOut ? (
                              <>
                                <p
                                  style={{
                                    color: '#c62828',
                                    fontWeight: 'bold'
                                  }}
                                >
                                  สินค้าหมด
                                </p>

                                <button disabled>
                                  สินค้าหมด
                                </button>
                              </>
                            ) : (
                              <>
                                <label>
                                  เลือกน้ำหนัก
                                  <select
                                    value={weight}
                                    onChange={event =>
                                      setSelectedWeights(
                                        current => ({
                                          ...current,
                                          [item.id]:
                                            Number(
                                              event.target.value
                                            )
                                        })
                                      )
                                    }
                                  >
                                    {(
                                      item.weight_options || []
                                    ).map(w => (
                                      <option
                                        key={w}
                                        value={w}
                                      >
                                        {w} กรัม
                                      </option>
                                    ))}
                                  </select>
                                </label>

                                <p>
                                  ราคา{' '}
                                  <b>
                                    {price.toFixed(2)}
                                    {' บาท'}
                                  </b>
                                </p>

                                <button
                                  className="primary"
                                  disabled={
                                    !(item.weight_options || [])
                                      .length
                                  }
                                  onClick={() =>
                                    addToCart(item)
                                  }
                                >
                                  + เพิ่มใส่ตะกร้า
                                </button>
                              </>
                            )}
                          </div>
                        </article>
                      );
                    })}
                  </div>
                </section>
              )
            )}

            <section className="panel">
              <h2>② เลือกแบบน้ำหรือแห้ง</h2>
              <div className="choices"><button className={method==='soup'?'active':''} onClick={()=>setMethod('soup')}>แบบน้ำ</button><button className={method==='dry'?'active':''} onClick={()=>setMethod('dry')}>แบบแห้ง</button></div>

              <div className="choices">
                {method === 'soup' && soups.map(item => (
                  <button
                    key={item.id}
                    className={
                      soup === item.name ? 'active' : ''
                    }
                    onClick={() => setSoup(item.name)}
                  >
                    {item.name}
                  </button>
                ))}
              </div>

              {spiceEnabled && <><h2>③ เลือกระดับความเผ็ด</h2><div className="choices">{allowedSpices.map(level=><button key={level} className={effectiveSpice===level?'active':''} onClick={()=>setSpice(level)}>{level}</button>)}</div></>}
              {invalidSpice&&<p className="sub">ตรวจสอบน้ำซุปและความเผ็ดของทุกถ้วยก่อนสั่งอาหาร หากเมนูเปลี่ยน กรุณาลบถ้วยเดิมแล้วเลือกใหม่</p>}
            </section>

            {sauceEnabled && (
              <section className="panel">
                <h2>④ เลือกน้ำจิ้ม</h2>
                <p className="sub">เลือกได้สูงสุด {maxCups} ถ้วย · ถ้วยละไม่เกิน {sauceSettings.cup_capacity} ช้อน</p>
                {sauceError && <p style={{ color: '#c62828' }}>{sauceError}</p>}
                <button className="primary" disabled={cupOffset+sauceCups.length>=maxCups} onClick={()=>setSauceCups(old=>[...old,{key:crypto.randomUUID(),type:'',ingredients:[]}])}>＋ เพิ่มถ้วยน้ำจิ้ม</button>
                {sauceCups.map((c,i)=><div className="panel" key={c.key}>
                  <div className="line"><b>น้ำจิ้มถ้วยที่ {cupOffset+i+1}</b><b>{money(priceSauceCup(c,i))} บาท</b><button onClick={()=>setSauceCups(old=>old.filter(x=>x.key!==c.key))}>ลบ</button></div>
                  <div className="choices">{[['recipe','สูตรร้าน'],['custom','ผสมเอง']].map(([type,label])=><button key={type} className={c.type===type?'active':''} onClick={()=>{if(c.type!==type)updateCup(c.key,{type,recipe_id:null,name:'',ingredients:[]});}}>{label}</button>)}</div>
                  {c.type==='recipe' && sauceRecipes.map(item=><label key={item.id} style={{display:'block',opacity:item.is_available===false?.6:1}}><input type="radio" name={'recipe-'+c.key} disabled={item.is_available===false} checked={String(c.recipe_id)===String(item.id)} onChange={()=>updateCup(c.key,{recipe_id:item.id,name:item.name})}/> {item.name} {item.is_available===false?' · สินค้าหมด':''} {item.description||''}</label>)}
                  {c.type==='custom' && <>{sauceIngredients.map(item=>{const count=Number(c.ingredients?.find(p=>String(p.ingredient_id)===String(item.id))?.spoons||0);return <div className="line" key={item.id}><span>{item.name} {item.is_available===false?' · สินค้าหมด':''}</span><div><button disabled={!count} onClick={()=>changeSpoons(c,item,-1)}>−</button> {count} ช้อน <button disabled={item.is_available===false||count>=Number(item.max_spoons)} onClick={()=>changeSpoons(c,item,1)}>+</button></div></div>;})}<p>รวม {(c.ingredients||[]).reduce((n,p)=>n+Number(p.spoons),0)} / {sauceSettings.cup_capacity} ช้อน</p></>}
                  {!validCup(c)&&<p className="sub">กรุณาเลือกน้ำจิ้มให้ครบ หรือลบถ้วยนี้</p>}
                </div>)}
                <p className="sub">ไม่รับน้ำจิ้ม สามารถข้ามได้ · ราคาจริงคำนวณใหม่เมื่อยืนยันออเดอร์</p>
              </section>
            )}

            </>}
            <section className="panel cart">
              <h2>
                🛒 ตะกร้าสินค้า ({cartCount})
              </h2>

              {!cartCount && <p>ยังไม่มีสินค้าในตะกร้า</p>}
              {productLines.map(({id,product,quantity,note})=><div className="unit-cart-line" key={id}>
                <div className="unit-cart-summary">
                  <span>{product.name} × {quantity} {product.unit_name || 'ชิ้น'}</span>
                  <b>{money(Number(product.price)*quantity)} บาท</b>
                </div>
                <label className="unit-note-label">หมายเหตุรายการนี้
                  <input aria-label={'แก้หมายเหตุ '+product.name} maxLength={200} value={note}
                    onChange={event=>updateProductNote(id,event.target.value)} onBlur={()=>finishProductNote(id)}/>
                </label>
                <div className="unit-quantity">
                  <button type="button" aria-label={'ลดจำนวน '+product.name+' ในตะกร้า'} onClick={()=>changeProduct(product,-1,note,id)}>−</button>
                  <output>{quantity}</output>
                  <button type="button" aria-label={'เพิ่มจำนวน '+product.name+' ในตะกร้า'} disabled={product.sold_out || productQuantity(productCart,product.id)>=99}
                    onClick={()=>changeProduct(product,1,note,id)}>+</button>
                </div>
              </div>)}
              {!!cart.length && (
                <>
                  {cart.map(item => (
                    <div
                      className="line"
                      key={item.cartId}
                    >
                      <span>
                        {item.name}
                        {' · '}
                        {item.grams} กรัม
                      </span>

                      <b>
                        {item.price.toFixed(2)}
                        {' บาท'}
                      </b>

                      <button
                        onClick={() =>
                          removeFromCart(item.cartId)
                        }
                      >
                        ลบ
                      </button>
                    </div>
                  ))}

                  <button onClick={clearCart}>
                    ล้างวัตถุดิบถ้วยนี้
                  </button>
                </>
              )}

              {sauceCups.map((cup, index) => (
                <div className="line" key={cup.key}>
                  <span>น้ำจิ้มถ้วยที่ {index + 1}: {sauceCupLabel(cup)}</span>
                  <b>{money(priceSauceCup(cup, index))} บาท</b>
                  <button onClick={() => setSauceCups(old => old.filter(x => x.key !== cup.key))}>ลบ</button>
                </div>
              ))}
              {sauceEnabled && <div className="line"><span>รวมน้ำจิ้ม</span><b>{money(sauceTotal)} บาท</b></div>}
              {hasBowls && <>
              <div className="line">
                <span>น้ำซุป</span>
                <b>{method==='dry'?'แบบแห้ง':soup || '-'}</b>
              </div>

              <div className="line">
                <span>ความเผ็ด</span>
                <b>{effectiveSpice||"ไม่ต้องเลือก"}</b>
              </div>

              <div className="line">
                <strong>น้ำหนักรวม</strong>
                <strong>{savedWeight+totalWeight} กรัม</strong>
              </div>
              </>}

              <div className="line">
                <strong>ยอดชำระทั้งหมด (ประมาณการ)</strong>
                <strong>
                  {money(grandTotal)} บาท
                </strong>
              </div>

              {bowls.map((b,i)=><div className="line" key={b.key}><span>ถ้วยที่ {i+1} · {b.weight} กรัม · {money(bowlPrices[i])} บาท</span><button onClick={()=>setBowls(old=>old.filter(x=>x.key!==b.key))}>ลบถ้วย</button></div>)}
              {salesConfig?.weighted_sales && hasBowls && <button disabled={invalidSpice || invalidSauces || !cart.length || cart.length>40 || bowls.length>=9 || (method==='soup'&&!soup)} onClick={()=>{addBowl();setCategory('mala');}}>+ เพิ่มถ้วยถัดไป</button>}
              {!formatAllowed && cartCount>0 && <p role="status">ร้านยังไม่เปิดขายในรูปแบบที่เลือก กรุณาปรับรายการในตะกร้า</p>}
              <h3>เลือกรับอาหาร</h3><div className="choices">{[['pickup','รับที่ร้าน'],['delivery','จัดส่ง']].map(([v,l])=><button key={v} className={fulfillment===v?'active':''} onClick={()=>{setFulfillment(v);if(v==='delivery'&&paymentMethod==='cash')setPaymentMethod('cod');}}>{l}</button>)}</div>
               <h3>เลือกวิธีชำระเงิน</h3>
              <div className="choices"><button disabled={fulfillment==='delivery'||!paymentChannels?.cash_enabled} className={paymentMethod==='cash'?'active':''} onClick={()=>setPaymentMethod('cash')}>ชำระเงินสดที่ร้าน</button><button disabled={!paymentChannels?.qr_enabled} className={paymentMethod==='promptpay'?'active':''} onClick={()=>setPaymentMethod('promptpay')}>ชำระผ่าน QR Code</button><button disabled={!paymentChannels?.cash_enabled&&!paymentChannels?.qr_enabled} className={paymentMethod==='cod'?'active':''} onClick={()=>setPaymentMethod('cod')}>ชำระเงินปลายทาง</button></div>
               {paymentMethod==='cod'&&<div className="choices">{[['cash','ชำระเงินสดปลายทาง'],['promptpay','ชำระผ่าน QR Code ปลายทาง']].map(([v,l])=><button key={v} disabled={v==='cash'?!paymentChannels?.cash_enabled:!paymentChannels?.qr_enabled} className={codType===v?'active':''} onClick={()=>setCodType(v)}>{l}</button>)}</div>}
              <button
                className="primary"
                disabled={!channelAllowed||invalidCart||submitting||!!pending}
                onClick={submitOrder}
              >
                {submitting
                  ? 'กำลังส่งออเดอร์...'
                  : 'ยืนยันสั่งอาหาร'}
              </button>

              <p className="sub">
                โปรดตรวจสอบยอดที่ร้านยืนยันก่อนชำระเงิน
              </p>
            </section>
            </fieldset>
            {payment && <section className="panel" ref={paymentPanel} style={{scrollMarginTop:24,background:'#ffffff',border:'1px solid #dddddd',borderRadius:16,padding:18,color:'#222'}}>
              <h2 style={{color:'#b50920',fontSize:20,margin:'0 0 12px'}}>ชำระเงิน</h2>
              <p style={{color:'#666',fontSize:14}}>ออเดอร์ {payment.order_number}</p>
              <div style={{textAlign:'center',padding:'12px 0 20px',borderBottom:'1px solid #dddddd'}}>
                <div style={{color:'#666',fontWeight:600}}>ยอดชำระทั้งหมด</div>
                <h2 style={{color:'#b50920',fontSize:32,margin:'8px 0 0'}}>{money(payment.total_amount)} บาท</h2>
              </div>
              {payment.payment_status==='pending' ? <>
                <div style={{textAlign:'center',padding:'16px 0 8px'}}>
                  <h3 style={{margin:'0 0 12px'}}>ชำระผ่าน QR Code</h3>
                  {qr && <img src={qr} alt="PromptPay QR" style={{width:420,height:'auto',maxWidth:'100%',display:'block',margin:'auto',borderRadius:8,border:'1px solid #ddd',boxSizing:'border-box',background:'#fff'}}/>}
                  {!qr && <p>กำลังเตรียม QR Code หากไม่แสดง กรุณาตรวจสอบสถานะออเดอร์</p>}
                  {qr && <p style={{margin:'8px 0'}}><a style={{color:'#666',fontSize:13,textDecoration:'underline'}} href={qr} download={`PromptPay-${payment.order_number}.png`}>บันทึกรูป QR Code</a></p>}
                  <p style={{fontSize:14,color:'#666'}}>สแกนผ่านแอปธนาคารเพื่อชำระเงิน</p>
                </div>
                <p>{payment.slip_mode_snapshot==='none'?'ไม่ต้องแนบสลิป ร้านจะตรวจสอบยอดเงิน':payment.slip_mode_snapshot==='optional'?'แนบสลิปได้ตามสะดวก ร้านจะตรวจสอบยอดเงิน':'ต้องแนบสลิปเพื่อให้ร้านตรวจสอบ'}</p>
                {payment.slip_mode_snapshot!=='none' && <> <button type="button" disabled={uploading||submitting} onClick={()=>slipInput.current?.click()} style={{display:'flex',flexDirection:'column',alignItems:'center',gap:8,padding:20,border:'1px dashed #c9c9c9',borderRadius:10,textAlign:'center',cursor:'pointer',position:'relative',marginBottom:12,width:'100%',background:'#fff',color:'#222',boxSizing:'border-box'}}>
                  <span aria-hidden="true" style={{fontSize:26}}>↑</span>
                  <strong>แนบสลิปการโอนเงิน</strong>
                  <span style={{fontSize:13,color:'#666'}}>JPG, PNG, WEBP ไม่เกิน 5 MB</span>
                  {slip && <span style={{overflowWrap:'anywhere'}}>{slip.name}</span>}
                </button>
                <input ref={slipInput} aria-label="แนบสลิปการโอนเงิน" type="file" accept="image/jpeg,image/png,image/webp" disabled={uploading||submitting} onChange={e=>{const file=e.target.files?.[0];if(file)setSlip(file);e.target.value='';}} style={{display:'none'}}/>
                <button className="primary" style={{width:'100%',minHeight:48,borderRadius:8}} disabled={!slip||!qr||uploading||submitting} onClick={uploadSlip}>{uploading?'กำลังส่งสลิป...':'ส่งหลักฐานการชำระเงิน'}</button></>}
                {['optional','none'].includes(payment.slip_mode_snapshot)&&<button disabled={uploading||submitting} onClick={()=>{setPayment(null);setSlip(null);setPage('tracking');}}>ติดตามการตรวจสอบยอดเงิน (ไม่ส่งสลิป)</button>}
                {<button disabled={uploading} onClick={()=>{setPayment(null);setSlip(null);setPage('tracking');}}>กลับไปติดตามออเดอร์</button>}
                {pending && <button disabled={uploading||submitting} onClick={submitOrder}>ตรวจสอบสถานะออเดอร์</button>}
              </> : <><p>{payment.payment_status==='reviewing'?'ส่งสลิปแล้ว รอร้านตรวจสอบ':payment.payment_status==='paid'?'ชำระเงินแล้ว':'สถานะ: '+payment.payment_status}</p><button onClick={()=>{setPayment(null);setSlip(null);setPage('tracking');}}>กลับไปติดตามออเดอร์</button></>}
            </section>}

          </>
        ) : (
          <>
            <h2>ระบบหลังร้าน</h2>

            {!session ? (
              <form
                className="panel login"
                onSubmit={login}
              >
                <label>
                  อีเมล
                  <input
                    type="email"
                    value={email}
                    onChange={event =>
                      setEmail(event.target.value)
                    }
                    required
                  />
                </label>

                <label>
                  รหัสผ่าน
                  <input
                    type="password"
                    value={password}
                    onChange={event =>
                      setPassword(event.target.value)
                    }
                    required
                  />
                </label>

                <button
                  className="primary"
                  type="submit"
                >
                  เข้าสู่ระบบ
                </button>
              </form>
            ) : checkingAdmin ? (
              <section className="panel">
                กำลังตรวจสอบสิทธิ์ผู้ดูแล...
              </section>
            ) : !isAdmin ? (
              <section className="panel">
                <h2>ไม่มีสิทธิ์จัดการร้าน</h2>

                <p>
                  กรุณาตรวจสอบสิทธิ์ในตาราง
                  admin_users
                </p>

                <button onClick={logout}>
                  ออกจากระบบ
                </button>
              </section>
            ) : (
              <section className="panel">
                <p>
                  ผู้ดูแล: {session.user.email}
                </p>

                <button onClick={logout}>
                  ออกจากระบบ
                </button>

                <div className="choices">
                  <button style={{background:adminTab==='orders'?'#650b10':'#a71920',color:'#fff',borderColor:'#a71920',fontWeight:600}}
                    className={
                      adminTab === 'orders'
                        ? 'active'
                        : ''
                    }
                    onClick={() =>
                      setAdminTab('orders')
                    }
                  >
                    ออเดอร์
                  </button>

                  <button style={{background:adminTab==='ingredients'?'#650b10':'#a71920',color:'#fff',borderColor:'#a71920',fontWeight:600}}
                    className={
                      adminTab === 'ingredients'
                        ? 'active'
                        : ''
                    }
                    onClick={() => {
                      setAdminTab('ingredients');
                      loadMenu();
                    }}
                  >
                    จัดการวัตถุดิบ
                  </button>
                  {owner&&<><button style={{background:adminTab==='finance'?'#650b10':'#a71920',color:'#fff',borderColor:'#a71920',fontWeight:600}} onClick={()=>setAdminTab('finance')}>การเงิน</button><button style={{background:adminTab==='inventory'?'#650b10':'#a71920',color:'#fff',borderColor:'#a71920',fontWeight:600}} onClick={()=>setAdminTab('inventory')}>สต็อกเพิ่มเติม</button></>}
                  {owner&&[['catalog','สินค้าและหมวดหมู่'],['expenses','ค่าใช้จ่าย'],['recipes','สูตรผลิต'],['sales-settings','ตั้งค่าการขาย'],['payment-settings','ตั้งค่าการชำระเงิน']].map(([key,label])=><button key={key} style={{background:adminTab===key?'#650b10':'#a71920',color:'#fff',fontWeight:600}} onClick={()=>setAdminTab(key)}>{label}</button>)}
                  {canPos&&<button style={{background:adminTab==='pos'?'#650b10':'#a71920',color:'#fff'}} onClick={()=>setAdminTab('pos')}>POS รับชำระเงิน</button>}
                  {owner&&<button style={{background:adminTab==='soups'?'#650b10':'#a71920',color:'#fff',borderColor:'#a71920',fontWeight:600}} className={adminTab==='soups'?'active':''} onClick={()=>{setAdminTab('soups');loadMenu();}}>จัดการน้ำซุป</button>}
                  <button style={{background:adminTab==='sauces'?'#650b10':'#a71920',color:'#fff',borderColor:'#a71920',fontWeight:600}} className={adminTab === 'sauces' ? 'active' : ''}
                    onClick={() => { setAdminTab('sauces'); loadSauces(); }}>
                    จัดการน้ำจิ้ม
                  </button>
                </div>

                {canPos && adminTab === 'pos' ? <PosPreview key={session.user.id} db={db} userId={session.user.id} cashierName={adminAccount?.display_name?.trim() || adminAccount?.username || "เจ้าของร้าน"}/> : owner && adminTab === 'payment-settings' ? <PaymentConfigurationPanel/> : owner && adminTab === 'sales-settings' ? <SalesConfigurationPanel db={db}/> : owner && ['catalog','expenses','recipes'].includes(adminTab) ? <OwnerSetupPanel key={adminTab} db={db} mode={adminTab}/> : owner && adminTab === 'finance' ? <FinancePanel db={db}/> : owner && adminTab === 'inventory' ? <InventoryPanel db={db}/> : adminTab === 'orders' ? (
                  <>
                    <h2>รายการออเดอร์</h2>

                    <button
                      className="primary"
                      onClick={loadOrders}
                    >
                      โหลดออเดอร์
                    </button>

                    <label>ค้นหาประวัติ<input value={historySearch} onChange={e=>setHistorySearch(e.target.value)} placeholder="เลขออเดอร์"/></label>
                    <label>วันที่รับออเดอร์<input type="date" value={historyDate} onChange={e=>setHistoryDate(e.target.value)}/></label>
                    <h3>ออเดอร์ที่กำลังดำเนินการ ({activeOrders.length})</h3>
                    {!activeOrders.length && <p style={{textAlign:'center',padding:20}}>✓ ไม่มีออเดอร์ที่กำลังดำเนินการ</p>}
                    {[...activeOrders,...pastOrders].map((order,index) => {
                      const closed=closedOrder(order);
                      const color=({pending:'#b91c1c',preparing:'#cc802d',ready:'#367b40',delivering:'#2563eb',arrived:'#367b40'})[order.order_status]||'#666';
                      const awaitingAcceptance=order.acceptance_required===true && !order.accepted_at && order.order_status==='pending';
                      const statusLabel=({pending:awaitingAcceptance?'รอตอบรับออเดอร์':'ออเดอร์ใหม่',preparing:'กำลังทำอาหาร',ready:order.fulfillment_type==='delivery'?'อาหารพร้อมส่ง':'อาหารพร้อมรับ',delivering:'กำลังนำส่ง',arrived:'อาหารมาถึงแล้ว',completed:'เสร็จสิ้น',cancelled:'ยกเลิก'})[order.order_status]||order.order_status;
                      const body=<>
                        <details open={awaitingAcceptance || undefined} style={{margin:"12px 0",padding:12,border:"1px solid #d6bdb4",borderRadius:10,background:"#fff"}}>
                        <summary style={{cursor:"pointer",fontSize:18,fontWeight:800,padding:8}}>ดูรายละเอียดออเดอร์</summary>
                        <p>เวลาสั่ง: {new Date(order.created_at).toLocaleString("th-TH")}</p>
                        {canManage && <><p>ลูกค้า: {order.customer_name || "ไม่ระบุ"} · โทร: {order.customer_phone || "ไม่ระบุ"}</p>{order.fulfillment_type === "delivery" && <><p>ที่อยู่: {order.delivery_address || "ไม่ระบุ"}</p>{order.delivery_latitude != null && order.delivery_longitude != null && <p><a href={`https://www.google.com/maps?q=${encodeURIComponent(order.delivery_latitude+","+order.delivery_longitude)}`} target="_blank" rel="noopener noreferrer">เปิดพิกัด GPS</a></p>}<p>หมายเหตุจัดส่ง: {order.delivery_note || "-"}</p></>}</>}
                        {order.order_note && <p>หมายเหตุออเดอร์: {order.order_note}</p>}
                        <p>
                          {order.soup_name}
                          {' · '}
                          {order.spice_level}
                        </p>

                        <p>การรับอาหาร: {order.fulfillment_type==='delivery'?'จัดส่ง':'รับที่ร้าน'} {order.payment_method==='cod'?' · '+(order.cod_payment_type==='promptpay'?'ชำระผ่าน QR Code ปลายทาง':'ชำระเงินสดปลายทาง'):''}</p>
                        {(order.order_bowls||[]).slice().sort((a,b)=>a.bowl_number-b.bowl_number).map(b=><section className="panel" key={b.id}><b>ถ้วยที่ {b.bowl_number} · {b.cooking_method==='dry'?'แบบแห้ง':b.soup_name} · {b.spice_level}</b>{b.bowl_note && <p>หมายเหตุถ้วย: {b.bowl_note}</p>}<p>น้ำหนัก {b.total_weight ?? "-"} กรัม · {money(b.total_amount)} บาท</p>{(order.order_items||[]).filter(i=>i.bowl_id===b.id).map(i=><p key={i.id}>{i.ingredient_name} · {i.weight_grams} กรัม · {money(i.price)} บาท</p>)}{(order.order_sauces||[]).filter(c=>c.bowl_id===b.id).map(c=><p key={c.id}>น้ำจิ้ม {c.cup_number}: {c.sauce_name} {Array.isArray(c.ingredients)?c.ingredients.map(p=>`${p.name||p.ingredient_name||'ส่วนผสม'} ${p.spoons} ช้อน`).join(', '):''} · {money(c.price)} บาท</p>)}</section>)}
                        {canManage && order.order_status!=='cancelled' && (!order.acceptance_required || order.accepted_at) && (order.order_product_items||[]).length>0 && <button type="button" onClick={()=>printOrderDocument({orders:order,created_at:order.created_at},true,{onError:setNotice})}>พิมพ์ใบสั่งอาหารครัว</button>}
                        <h3>รายการสินค้า</h3>
                        {(order.order_product_items||[]).map(item=><div className="line" key={item.id}><span>{item.product_name} × {item.quantity}{item.note && <small className="unit-order-note">หมายเหตุ: {item.note}</small>}</span><b>{money(Number(item.unit_price)*item.quantity)} บาท</b></div>)}

                        {(order.order_items || []).filter(i=>!(order.order_bowls||[]).some(b=>b.id===i.bowl_id)).map(
                          item => (
                            <div
                              className="line"
                              key={item.id}
                            >
                              <span>
                                {item.ingredient_name}
                                {' · '}
                                {item.weight_grams}
                                {' กรัม'}
                              </span>

                              <b>
                                {Number(
                                  item.price
                                ).toFixed(2)}
                                {' บาท'}
                              </b>
                            </div>
                          )
                        )}

                        {(order.order_sauces || []).some(c=>!(order.order_bowls||[]).some(b=>b.id===c.bowl_id)) && <>
                          <h3>น้ำจิ้ม</h3>
                          {order.order_sauces.filter(c=>!(order.order_bowls||[]).some(b=>b.id===c.bowl_id)).map(cup => (
                            <div className="line" key={cup.id}>
                              <span>ถ้วยที่ {cup.cup_number}: {cup.sauce_name}
                                {cup.sauce_type === 'custom' && Array.isArray(cup.ingredients) &&
                                  ' · ' + cup.ingredients.map(part => `${part.name || part.ingredient_name || 'ส่วนผสม'} ${part.spoons} ช้อน`).join(', ')}
                              </span>
                              <b>{money(cup.price)} บาท</b>
                            </div>
                          ))}
                        </>}
                        <p>
                          น้ำหนักรวม:
                          {' '}
                          {order.total_weight}
                          {' กรัม'}
                        </p>

                        <p>วิธีชำระเงิน: {({cash:'ชำระเงินสดที่ร้าน',promptpay:'ชำระผ่าน QR Code',cod:order.cod_payment_type==='promptpay'?'ชำระผ่าน QR Code ปลายทาง':'ชำระเงินสดปลายทาง'})[order.payment_method] || order.payment_method || '-'}</p>
                        <p>การชำระเงิน: {({pending:'รอชำระเงิน',reviewing:'รอตรวจสอบสลิป',paid:'ชำระแล้ว',rejected:'ปฏิเสธสลิป'})[order.payment_status] || order.payment_status}</p>
                        <p>ยอดรวม: <strong>{money(order.total_amount)} บาท</strong></p>
                        <p>สถานะออเดอร์: {awaitingAcceptance ? "รอร้านตอบรับออเดอร์" : ({pending:'รอดำเนินการ',preparing:'กำลังทำอาหาร',ready:'อาหารพร้อมส่งมอบ',delivering:'กำลังนำส่ง',arrived:'อาหารมาถึงแล้ว',completed:'เสร็จสิ้น'})[order.order_status] || order.order_status}</p>
                        </details>
                        <div className="choices">
                          {canManage && awaitingAcceptance && <button disabled={orderBusy} onClick={()=>orderAction(order,'accept_customer_order')} style={{display:'block',width:'100%',flexBasis:'100%',minHeight:64,padding:'16px 20px',margin:'12px 0',background:'#15803d',color:'#fff',border:'2px solid #166534',borderRadius:12,fontSize:22,fontWeight:800,boxShadow:'0 3px 8px #0002',opacity:orderBusy?0.6:1}}>{orderBusy?'กำลังดำเนินการ…':'✓ ตอบรับออเดอร์'}</button>}
                          {canManage && awaitingAcceptance && <button disabled={orderBusy} style={{width:'100%',background:'#fff',color:'#b91c1c',border:'1px solid #b91c1c',padding:12}} onClick={()=>setRejectForm({id:order.id,reason:'สินค้าหมด',other:''})}>ปฏิเสธออเดอร์</button>}
                          {canManage && awaitingAcceptance && rejectForm?.id===order.id && <div style={{width:'100%',padding:12,border:'1px solid #b91c1c',borderRadius:8}}>
                            <strong>เลือกเหตุผลปฏิเสธ {order.order_number}</strong>
                            {['สินค้าหมด','ร้านปิดแล้ว','ออเดอร์เต็ม','อยู่นอกพื้นที่จัดส่ง','เหตุผลอื่น ๆ'].map(r=><label key={r} style={{display:'block',padding:8}}><input type="radio" name={'reject-'+order.id} checked={rejectForm.reason===r} disabled={orderBusy} onChange={()=>setRejectForm(f=>({...f,reason:r}))}/> {r}</label>)}
                            {rejectForm.reason==='เหตุผลอื่น ๆ' && <textarea maxLength={300} value={rejectForm.other} disabled={orderBusy} placeholder="ระบุเหตุผล" onChange={e=>setRejectForm(f=>({...f,other:e.target.value}))}/>}
                            <p>ลูกค้าจะเห็นเหตุผลนี้และไม่ต้องชำระเงิน</p>
                            <button disabled={orderBusy || (rejectForm.reason==='เหตุผลอื่น ๆ' && !rejectForm.other.trim())} style={{background:'#b91c1c',color:'#fff'}} onClick={()=>{if(window.confirm('ยืนยันปฏิเสธ '+order.order_number+'?')) orderAction(order,'reject_customer_order',rejectForm.reason==='เหตุผลอื่น ๆ'?rejectForm.other.trim():rejectForm.reason);}}>ยืนยันปฏิเสธ</button>
                            <button disabled={orderBusy} onClick={()=>setRejectForm(null)}>กลับ</button>
                          </div>}
                          {order.order_status==='cancelled' && order.cancelled_by==='shop' && <p>ร้านปฏิเสธ: {order.cancellation_reason||'ไม่ระบุ'}</p>}
                          {owner && ['promptpay','cod'].includes(order.payment_method) && order.slip_url && <button onClick={()=>openSlip(order)}>เปิดดูสลิป</button>}
                          {owner && !awaitingAcceptance && !order.cancelled_at && ((order.payment_status==='reviewing'&&order.slip_url)||(order.payment_status==='pending'&&['optional','none'].includes(order.slip_mode_snapshot))) && ((order.payment_method==='promptpay'&&order.order_status==='pending')||(order.payment_method==='cod'&&order.cod_payment_type==='promptpay'&&(order.fulfillment_type==='delivery'?order.order_status==='arrived':order.order_status==='ready'))) && <>
                            <button disabled={orderBusy} onClick={()=>orderAction(order,'review_order_payment',true)}>อนุมัติการชำระเงิน</button>
                            {order.payment_status==='reviewing'&&order.slip_url&&<button disabled={orderBusy} onClick={()=>orderAction(order,'review_order_payment',false)}>ปฏิเสธสลิป</button>}
                          </>}
                          {!awaitingAcceptance && owner && order.payment_method === 'cash' && order.payment_status === 'pending' && order.order_status === 'pending' && <button disabled={orderBusy} onClick={()=>orderAction(order,'confirm_cash_payment')}>ยืนยันรับเงินสด</button>}
                          {!awaitingAcceptance && canManage && order.order_status === 'pending' && (order.payment_status === 'paid' || (order.payment_method === 'cod' && order.payment_status === 'pending')) && <button disabled={orderBusy} onClick={()=>orderAction(order,'start_paid_order')}>เริ่มทำอาหาร</button>}
                          {canManage && order.order_status==='preparing' && (order.payment_status==='paid'||(order.payment_method==='cod'&&order.payment_status==='pending')) && <button disabled={orderBusy} onClick={()=>orderAction(order,'mark_order_ready')}>ทำอาหารเสร็จแล้ว</button>}
                          {canManage && order.fulfillment_type==='delivery' && order.order_status==='ready' && (order.payment_status==='paid'||(order.payment_method==='cod'&&order.payment_status==='pending')) && <button disabled={orderBusy} onClick={()=>orderAction(order,'start_order_delivery')}>เริ่มจัดส่ง</button>}
                          {canManage && order.fulfillment_type==='delivery' && order.order_status==='delivering' && <button disabled={orderBusy} onClick={()=>orderAction(order,'mark_order_arrived')}>อาหารมาถึงแล้ว</button>}
                          {owner && order.payment_method==='cod' && (order.cod_payment_type||'cash')==='cash' && order.payment_status==='pending' && (order.fulfillment_type==='delivery'?order.order_status==='arrived':order.order_status==='ready') && <button disabled={orderBusy} onClick={()=>orderAction(order,'confirm_cod_payment')}>ยืนยันรับเงินปลายทาง</button>}
                          {canManage && order.payment_status==='paid' && (order.fulfillment_type==='delivery'?order.order_status==='arrived':order.order_status==='ready') && <button disabled={orderBusy} onClick={()=>orderAction(order,'complete_paid_order')}>ปิดออเดอร์</button>}
                        </div>
                      </>;
                      return <React.Fragment key={order.id}>
                        {index===activeOrders.length && <h3>ประวัติออเดอร์ที่เสร็จสิ้น ({pastOrders.length})</h3>}
                        {closed ? <details className="panel" style={{padding:12,marginBottom:8}}><summary style={{cursor:'pointer'}}><b>{order.order_status==='completed'?'✓':'×'} {order.order_number} · {money(order.total_amount)} บาท</b><small> {order.order_bowls?.length||1} ถ้วย · {statusLabel}</small></summary>{body}</details> : <article className="order" style={{border:`2px solid ${color}`,padding:12,marginBottom:16,display:'block'}}><div style={{background:color,color:'#fff',padding:14,borderRadius:8}}><div className="line"><strong style={{fontSize:22}}>{order.order_number}</strong><b>{statusLabel}</b></div><p>รับออเดอร์มาแล้ว {elapsed(order)} นาที</p><b>{money(order.total_amount)} บาท</b></div>{body}</article>}
                      </React.Fragment>;
                    })}
                    {!pastOrders.length && <p>ไม่มีประวัติออเดอร์ที่ตรงกับการค้นหา</p>}

                  </>
                ) : adminTab === 'soups' ? (owner?<>
                  <h2>จัดการน้ำซุป</h2><p>ฐานข้อมูลใช้ร่วมกับเว็บไซต์หลัก ยังไม่ควรบันทึกการตั้งค่าใหม่จนกว่าเว็บไซต์หลักรองรับ</p>
                  <button onClick={()=>setSoupForm({...blankSoup})}>+ เพิ่มน้ำซุป</button>
                  {allSoups.map(x=><div className="line" key={x.id}><span>{x.name} · {x.is_available?'เปิดขาย':'ปิดขาย'}</span><button onClick={()=>setSoupForm({...x})}>แก้ไข</button><button disabled={saving} onClick={()=>deleteSoup(x)}>ลบ</button></div>)}
                  <form className="panel" onSubmit={e=>saveSoup(e,false)}><h3>{soupForm.id?'แก้ไขน้ำซุป':'เพิ่มน้ำซุป'}</h3>
                  <label>ชื่อ<input required value={soupForm.name} onChange={e=>setSoupForm(o=>({...o,name:e.target.value}))}/></label>
                  <label>รายละเอียด<input value={soupForm.description||''} onChange={e=>setSoupForm(o=>({...o,description:e.target.value}))}/></label>
                  <label>ลำดับ<input type="number" step="1" required value={soupForm.sort_order} onChange={e=>setSoupForm(o=>({...o,sort_order:e.target.value}))}/></label>
                  <label><input type="checkbox" checked={soupForm.is_available} onChange={e=>setSoupForm(o=>({...o,is_available:e.target.checked}))}/> เปิดขาย</label>
                  {spiceFields(soupForm,setSoupForm)}<button className="primary" disabled={saving} type="submit">บันทึกน้ำซุป</button></form>
                  <form className="panel" onSubmit={e=>saveSoup(e,true)}><h3>ตั้งค่าแบบแห้ง</h3>{spiceFields(dryForm,setDryForm)}<button className="primary" disabled={saving} type="submit">บันทึกแบบแห้ง</button></form>
                </>:<p>ไม่มีสิทธิ์</p>) : adminTab === 'sauces' ? (
                  <>
                    <h2>จัดการน้ำจิ้ม</h2>
                    <button onClick={loadSauces}>รีเฟรชข้อมูลน้ำจิ้ม</button>
                    <form className="panel" onSubmit={saveSauceSettings}>
                      <h3>ตั้งค่าระบบน้ำจิ้ม</h3>
                      <label><input type="checkbox" checked={Boolean(sauceSettings.is_enabled)}
                        onChange={e => setSauceSettings(old => ({ ...old, is_enabled: e.target.checked }))} /> เปิดใช้งานน้ำจิ้ม</label>
                      {[
                        ['max_cups', 'จำนวนถ้วยสูงสุด', 1],
                        ['cup_capacity', 'ความจุถ้วย (ช้อน)', 0.5],
                        ['min_spoons', 'จำนวนช้อนขั้นต่ำ', 0.5],
                        ['max_ingredient_types', 'ชนิดส่วนผสมสูงสุด', 1],
                        ...(Array.isArray(sauceSettings.cup_prices) ? [] : [['custom_cup_price', 'ราคาเบสผสมเอง (บาท)', 0.01]])
                      ].map(([field, label, step]) => (
                        <label key={field} style={{display:'block',margin:'12px 0'}}>{label}
                          <input type="number" min="0" step={step} value={sauceSettings[field]}
                            onChange={e => setSauceSettings(old => ({ ...old, [field]: e.target.value, ...(field==='max_cups' && Array.isArray(old.cup_prices) ? {cup_prices:Array.from({length:Math.min(10,Math.max(0,Number(e.target.value)||0))},(_,i)=>old.cup_prices[i]??'')} : {}) }))} required />
                        </label>
                      ))}
                      <label style={{display:'block',margin:'12px 0'}}><input type="checkbox" checked={Array.isArray(sauceSettings.cup_prices)} onChange={e=>setSauceSettings(old=>({...old,cup_prices:e.target.checked?Array.from({length:Math.min(10,Math.max(1,Number(old.max_cups)||1))},()=>''):null}))}/> กำหนดราคารายถ้วย</label>
                      {Array.isArray(sauceSettings.cup_prices) ? <><p>ราคาเดียวกันทั้งสูตรร้านและผสมเอง · 0 บาท = ฟรี</p>{sauceSettings.cup_prices.map((p,i)=><label key={i} style={{display:'block',margin:'10px 0'}}>ถ้วยที่ {i+1} <input type="number" min="0" step="0.01" required value={p} onChange={e=>setSauceSettings(old=>({...old,cup_prices:old.cup_prices.map((v,j)=>j===i?e.target.value:v)}))}/> บาท</label>)}</> : <label>โหมดถ้วยแรกฟรี
                        <select value={sauceSettings.free_cup_mode} onChange={e => setSauceSettings(old => ({ ...old, free_cup_mode: e.target.value }))}>
                          <option value="none">ไม่ฟรี</option>
                          <option value="full_cup">ฟรีทั้งถ้วยแรก</option>
                          <option value="base_only">ฟรีเฉพาะราคาเบสผสมเองถ้วยแรก</option>
                          <option value="recipe_only">ฟรีถ้วยแรกเฉพาะสูตรร้าน</option>
                        </select>
                      </label>}
                      <button type="submit" className="primary" disabled={saving || !owner}>บันทึกการตั้งค่า</button>
                    </form>
                    <div className="choices">
                      <button className={sauceEditor === 'recipes' ? 'active' : ''} onClick={() => beginSauceEdit('recipes')}>สูตรน้ำจิ้มร้าน</button>
                      <button className={sauceEditor === 'ingredients' ? 'active' : ''} onClick={() => beginSauceEdit('ingredients')}>ส่วนผสมผสมเอง</button>
                    </div>
                    <form className="panel" onSubmit={saveSauceEntry}>
                      <h3>{sauceEditId ? 'แก้ไข' : 'เพิ่ม'}{sauceEditor === 'recipes' ? 'สูตรน้ำจิ้ม' : 'ส่วนผสมน้ำจิ้ม'}</h3>
                      <label>ชื่อ<input required value={sauceForm.name || ''} onChange={e => setSauceForm(old => ({ ...old, name: e.target.value }))} /></label>
                      <label>คำอธิบาย (ไม่บังคับ)<input value={sauceForm.description || ''} onChange={e => setSauceForm(old => ({ ...old, description: e.target.value }))} /></label>
                      <label>{sauceEditor === 'recipes' ? 'ราคาต่อถ้วย (บาท)' : 'ราคาต่อช้อน (บาท)'}
                        <input type="number" min="0" step="0.01" required
                          value={sauceEditor === 'recipes' ? sauceForm.price : sauceForm.price_per_spoon}
                          onChange={e => setSauceForm(old => ({ ...old, [sauceEditor === 'recipes' ? 'price' : 'price_per_spoon']: e.target.value }))} />
                      </label>
                      {sauceEditor === 'ingredients' && <label>จำนวนช้อนสูงสุดต่อส่วนผสม
                        <input type="number" min="0" step="0.5" required value={sauceForm.max_spoons}
                          onChange={e => setSauceForm(old => ({ ...old, max_spoons: e.target.value }))} />
                      </label>}
                      <label>ลำดับการแสดง<input type="number" step="1" value={sauceForm.sort_order ?? 0}
                        onChange={e => setSauceForm(old => ({ ...old, sort_order: e.target.value }))} /></label>
                      <label><input type="checkbox" checked={sauceForm.is_available !== false}
                        onChange={e => setSauceForm(old => ({ ...old, is_available: e.target.checked }))} /> เปิดขาย</label>
                      <button type="submit" className="primary" disabled={saving}>บันทึก</button>
                      {sauceEditId && <button type="button" onClick={() => beginSauceEdit(sauceEditor)}>ยกเลิกการแก้ไข</button>}
                    </form>
                    {(sauceEditor === 'recipes' ? sauceRecipes : sauceIngredients).map(item => (
                      <article className="order" key={item.id}>
                        <b>{item.name}</b>
                        <p>{item.description || 'ไม่มีคำอธิบาย'} · {money(sauceEditor === 'recipes' ? item.price : item.price_per_spoon)} บาท{ sauceEditor === 'ingredients' ? '/ช้อน' : '/ถ้วย' }</p>
                        <p>{item.is_available === false ? 'ปิดขาย' : 'เปิดขาย'}</p>
                        <button onClick={() => beginSauceEdit(sauceEditor, item)}>แก้ไข</button>
                        <button disabled={saving} onClick={() => toggleSauceEntry(sauceEditor, item)}>{item.is_available === false ? 'เปิดขาย' : 'ปิดขาย'}</button>
                      </article>
                    ))}
                  </>
                ) : (
                  <>
                    <h2>จัดการวัตถุดิบ</h2>

                    <p>
                      ปิดขาย = หน้าร้านแสดง
                      "สินค้าหมด"
                    </p>

                    <button onClick={newIngredient}>
                      + เพิ่มวัตถุดิบใหม่
                    </button>

                    <form
                      className="panel"
                      onSubmit={saveIngredient}
                    >
                      <h3>
                        {editingId
                          ? 'แก้ไขวัตถุดิบ'
                          : 'เพิ่มวัตถุดิบใหม่'}
                      </h3>

                      <label>
                        ชื่อวัตถุดิบ
                        <input
                          value={itemForm.name}
                          onChange={event =>
                            changeItem(
                              'name',
                              event.target.value
                            )
                          }
                          required
                        />
                      </label>

                      <label>
                        หมวดหมู่
                        <input
                          value={itemForm.category}
                          onChange={event =>
                            changeItem(
                              'category',
                              event.target.value
                            )
                          }
                          required
                        />
                      </label>

                      <label>
                        ราคาต่อ 100 กรัม
                        <input
                          type="number"
                          min="0.01"
                          step="0.01"
                          value={
                            itemForm.price_per_100g
                          }
                          onChange={event =>
                            changeItem(
                              'price_per_100g',
                              event.target.value
                            )
                          }
                          required
                        />
                      </label>

                      <label>
                        ตัวเลือกน้ำหนัก (กรัม)
                        <input
                          value={
                            itemForm.weight_options
                          }
                          onChange={event =>
                            changeItem(
                              'weight_options',
                              event.target.value
                            )
                          }
                          placeholder="50,100,150,200"
                          required
                        />
                      </label>

                      <label>
                        <input
                          type="checkbox"
                          checked={
                            itemForm.is_available
                          }
                          onChange={event =>
                            changeItem(
                              'is_available',
                              event.target.checked
                            )
                          }
                        />
                        เปิดขายสินค้า
                      </label>

                      <button
                        className="primary"
                        type="submit"
                        disabled={saving}
                      >
                        {saving
                          ? 'กำลังบันทึก...'
                          : 'บันทึกข้อมูล'}
                      </button>

                      {editingId && (
                        <button
                          type="button"
                          onClick={newIngredient}
                        >
                          ยกเลิกการแก้ไข
                        </button>
                      )}
                    </form>

                    <h3>วัตถุดิบทั้งหมด</h3>

                    {ingredients.map(item => (
                      <article
                        className="order"
                        key={item.id}
                      >
                        <b>{item.name}</b>

                        <p>
                          {item.category}
                          {' · '}
                          {item.price_per_100g}
                          {' บาท / 100 กรัม'}
                        </p>

                        <p>
                          น้ำหนัก:
                          {' '}
                          {(
                            item.weight_options || []
                          ).join(', ')}
                          {' กรัม'}
                        </p>

                        <p
                          style={{
                            color:
                              item.is_available === false
                                ? '#c62828'
                                : 'inherit'
                          }}
                        >
                          {item.is_available === false
                            ? 'สินค้าหมด'
                            : 'เปิดขาย'}
                        </p>

                        <button
                          onClick={() =>
                            editIngredient(item)
                          }
                        >
                          แก้ไข
                        </button>

                        <button
                          disabled={saving}
                          onClick={() =>
                            toggleIngredient(item)
                          }
                        >
                          {item.is_available === false
                            ? 'เปิดขายอีกครั้ง'
                            : 'ปิดขาย / สินค้าหมด'}
                        </button>
                      </article>
                    ))}
                  </>
                )}
              </section>
            )}
          </>
        )}

        {rejectSuccess && page==='admin' && <div role="status" style={{position:'fixed',bottom:24,left:'50%',transform:'translateX(-50%)',width:'min(90vw,480px)',boxSizing:'border-box',zIndex:9999,background:'#b91c1c',color:'#fff',padding:20,borderRadius:12,textAlign:'center',boxShadow:'0 4px 20px #0004'}}><strong style={{fontSize:22}}>✓ ยกเลิกออเดอร์สำเร็จ</strong><p>{rejectSuccess.number}</p><p>เหตุผล: {rejectSuccess.reason}</p><button style={{background:'#fff',color:'#991b1b'}} onClick={()=>setRejectSuccess(null)}>ปิด</button></div>}
        {notice && (
          <div
            className="notice"
            onClick={() => setNotice('')}
          >
            {notice} ✕
          </div>
        )}
      </main>

      <footer>
        หม่าล่าทั่ง · Mala Tang
      </footer>
    </>
  );
}

createRoot(
  document.getElementById('root')
).render(new URLSearchParams(window.location.search).get("pos-display") ? <PosCustomerDisplay/> : <App />);

function FinancePanel({db}) {
 const [posAudit,setPosAudit]=useState(null),[posAuditError,setPosAuditError]=useState('');
 async function loadPosAudit(){setPosAudit(null);setPosAuditError('');try{const {data,error}=await db.rpc('pos_finance_reconciliation',{p_start:start,p_end:end});if(error)throw error;setPosAudit(data);}catch(e){setPosAuditError(e.message);}}
 const today=new Date().toLocaleDateString('sv-SE',{timeZone:'Asia/Bangkok'});
 const [start,S]=useState(today),[end,E]=useState(today),[summary,U]=useState(null),[rows,R]=useState([]),[orders,O]=useState([]),[expenses,EX]=useState([]),[cats,C]=useState([]),[error,X]=useState(''),[busy,B]=useState(false),[view,V]=useState('dashboard'),[uid,ID]=useState(''),[target,T]=useState('0');
 const modes=[['summary','สรุป'],['chart','กราฟกำไร–ขาดทุน'],['calendar','ปฏิทิน'],['ledger','รายรับ–รายจ่าย'],['product','กำไรรายสินค้า'],['expense','แยกค่าใช้จ่าย'],['target','เป้าหมาย / จุดคุ้มทุน'],['orders','กำไรรายออเดอร์'],['loss','แจ้งเตือนขาดทุน'],['dashboard','แดชบอร์ดผู้บริหาร']];
 useEffect(()=>{let alive=true;db.auth.getUser().then(({data})=>{if(!alive||!data?.user)return;const id=data.user.id;ID(id);try{const saved=localStorage.getItem('finance-view-'+id);if(modes.some(m=>m[0]===saved))V(saved);}catch{}});return()=>{alive=false;};},[]);
 function change(v){V(v);try{if(uid)localStorage.setItem('finance-view-'+uid,v);}catch{}}
 async function load(){if(start>end){X('วันที่เริ่มต้องไม่เกินวันที่สิ้นสุด');return;}B(true);X('');U(null);R([]);O([]);EX([]);C([]);try{const args={p_start:start,p_end:end};const results=await Promise.all(['shop_finance_summary','shop_finance_daily','shop_order_profit_326'].map(n=>db.rpc(n,args)));for(const r of results)if(r.error)throw r.error;U(results[0].data);R(results[1].data||[]);O(results[2].data||[]);const extra=await Promise.all([db.from('shop_expenses').select('*').gte('expense_date',start).lte('expense_date',end).limit(1000),db.from('expense_categories').select('*').limit(1000)]);if(extra.some(r=>r.error))X('โหลดรายละเอียดค่าใช้จ่ายไม่สำเร็จ');else{EX(extra[0].data||[]);C(extra[1].data||[]);if(extra[0].data.length>=1000)X('รายละเอียดค่าใช้จ่ายอาจไม่ครบ (จำกัด 1,000 รายการ)');}}catch(e){X(e.message);}finally{B(false);}}
 const money=v=>v==null?'ไม่ทราบ':Number(v).toLocaleString('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2})+' บาท';
 const color=v=>v==null?'#b45309':Number(v)<0?'#dc2626':'#15803d';
 const card={padding:14,border:'1px solid #ddd',borderRadius:10};const grid={display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(145px,1fr))',gap:10};
 const daily=(items=rows)=><div style={{overflowX:'auto'}}><table style={{width:'100%'}}><thead><tr><th>วันที่</th><th>ยอดขาย</th><th>กำไรสุทธิ</th></tr></thead><tbody>{items.map(r=><tr key={r.report_date}><td>{r.report_date}</td><td>{money(r.sales)}</td><td style={{color:color(r.net_profit)}}>{money(r.net_profit)}</td></tr>)}</tbody></table></div>;
 const orderTable=(items=orders)=><div style={{overflowX:'auto'}}><table style={{width:'100%'}}><thead><tr><th>ออเดอร์</th><th>ยอดขาย</th><th>ต้นทุนที่บันทึก</th><th>กำไรขั้นต้น</th></tr></thead><tbody>{items.map(r=><tr key={r.order_id}><td>{r.order_number}</td><td>{money(r.revenue)}</td><td>{money(r.recorded_cost)}</td><td style={{color:color(r.gross_profit??r.recorded_gross_profit)}}>{money(r.gross_profit??r.recorded_gross_profit)}{r.recorded_gross_profit!=null && <small> (ตามต้นทุนที่บันทึก)</small>}</td></tr>)}</tbody></table></div>;
 const max=Math.max(1,...rows.map(r=>Math.abs(Number(r.net_profit)||0)));
 const totals=Object.entries(expenses.reduce((a,r)=>{const n=cats.find(c=>c.id===r.category_id)?.name||'ไม่ระบุ';a[n]=(a[n]||0)+Number(r.amount);return a;},{}));
 const overview=summary&&<div style={grid}>{[['ยอดขาย',summary.sales],['ต้นทุนที่บันทึก',summary.recorded_cost],['ค่าใช้จ่าย',summary.expenses],['กำไรสุทธิ',summary.net_profit]].map(([n,v])=><div key={n} style={card}>{n}<h3 style={{color:n==='กำไรสุทธิ'?color(v):undefined}}>{money(v)}</h3></div>)}</div>;
 return <section><h2>รายงานการเงิน</h2><div style={{border:'1px solid #ddd',padding:12,borderRadius:10,marginBottom:12}}><h3>ตรวจสอบยอดรับเงิน POS</h3><p>ใช้ช่วงวันที่ด้านล่างตามวันที่รับเงิน ยอดนี้เป็นส่วนหนึ่งของออเดอร์เดิม ห้ามนำไปบวกยอดขายซ้ำ</p><button onClick={loadPosAudit}>ตรวจสอบยอด POS</button>{posAuditError&&<p role="alert">{posAuditError}</p>}{posAudit&&<><p>จำนวนใบรับเงิน {posAudit.receipts} · เงินสด {money(posAudit.cash)} · PromptPay {money(posAudit.promptpay)}</p><p>ต้นทุนที่บันทึก {money(posAudit.recorded_cost)} · ต้นทุนไม่ครบ {posAudit.incomplete_cost} บิล · ไม่มีข้อมูลต้นทุน {posAudit.missing_snapshot} บิล</p><p>รายการยอดหรือสถานะไม่ตรง {posAudit.exceptions} บิล</p>{Number(posAudit.incomplete_cost)===0&&Number(posAudit.exceptions)===0?<p>กำไรขั้นต้นก่อนค่าใช้จ่าย {money(Number(posAudit.cash)+Number(posAudit.promptpay)-Number(posAudit.recorded_cost))}</p>:<p>ยังไม่สามารถสรุปกำไรที่ถูกต้องได้</p>}</>}</div><div style={{display:'flex',flexWrap:'wrap',gap:8}}><label>จาก <input type="date" value={start} onChange={e=>S(e.target.value)}/></label><label>ถึง <input type="date" value={end} onChange={e=>E(e.target.value)}/></label><button disabled={busy} onClick={load} style={{background:'#941c24',color:'white'}}>โหลดรายงาน</button></div><label>รูปแบบรายงาน <select value={view} onChange={e=>change(e.target.value)}>{modes.map(([v,n])=><option key={v} value={v}>{n}</option>)}</select></label><p role="alert">{error}</p>{summary&&<><p>จำนวน {summary.orders} ออเดอร์ · ต้นทุนไม่ครบ {summary.incomplete_cost_orders} ออเดอร์</p>{['summary','dashboard'].includes(view)&&overview}{view==='dashboard'&&<><h3>รายวัน</h3>{daily()}<h3>รายออเดอร์</h3>{orderTable()}</>}{view==='chart'&&<div>{rows.map(r=><div key={r.report_date} style={card}>{r.report_date} · {money(r.net_profit)}<div style={{height:12,width:`${Math.abs(Number(r.net_profit)||0)/max*100}%`,background:color(r.net_profit)}}/></div>)}</div>}{view==='calendar'&&<div style={grid}>{rows.map(r=><div key={r.report_date} style={card}><strong>{r.report_date}</strong><p>ยอดขาย {money(r.sales)}</p><p style={{color:color(r.net_profit)}}>สุทธิ {money(r.net_profit)}</p></div>)}</div>}{view==='ledger'&&<>{daily()}<h3>รายการค่าใช้จ่าย</h3>{expenses.map(r=><p key={r.id}>{r.expense_date} · {cats.find(c=>c.id===r.category_id)?.name||'ไม่ระบุ'} · {money(r.amount)} · {r.note}</p>)}</>}{view==='product'&&<p>ยังไม่รองรับกำไรแยกรายสินค้า: ต้องเพิ่มข้อมูลต้นทุนรายรายการในฐานข้อมูลก่อน ไม่ใช้กำไรรายออเดอร์แทน</p>}{view==='expense'&&<>{totals.map(([n,v])=><div key={n} style={card}>{n} · {money(v)}</div>)}{!totals.length&&<p>ไม่มีรายละเอียดค่าใช้จ่าย</p>}</>}{view==='target'&&<>{overview}<label>เป้าหมายกำไรสุทธิ (บาท)<input type="number" min="0" value={target} onChange={e=>T(e.target.value)}/></label><p>กำไรที่ยังขาดจากเป้าหมาย: {summary.net_profit==null?'ต้นทุนไม่ครบ':money(Math.max(0,Number(target)-Number(summary.net_profit)))}</p><p>จุดคุ้มทุนยอดขายยังคำนวณไม่ได้จนกว่าจะแยกต้นทุนคงที่และผันแปร</p></>}{view==='orders'&&orderTable()}{view==='loss'&&<><h3>วันที่ขาดทุน</h3>{daily(rows.filter(r=>r.net_profit!=null&&Number(r.net_profit)<0))}<h3>ออเดอร์ขาดทุนขั้นต้น</h3>{orderTable(orders.filter(r=>r.gross_profit!=null&&Number(r.gross_profit)<0))}<p>รายการต้นทุนไม่ครบไม่ถูกนับเป็นกำไรหรือขาดทุน</p></>}</>}</section>;
}
function InventoryPanel({db}) {
 const [rows,R]=useState([]),[units,U]=useState([]),[conversions,C]=useState([]),[id,I]=useState(''),[unit,V]=useState(''),[qty,Q]=useState(''),[cost,K]=useState(''),[kind,T]=useState('stock_in'),[note,N]=useState(''),[msg,M]=useState(''),[busy,B]=useState(false);
 async function load(){try{const rs=await Promise.all(['inventory_resources','inventory_units','inventory_unit_conversions'].map(t=>db.from(t).select('*')));for(const r of rs)if(r.error)throw r.error;R(rs[0].data||[]);U(rs[1].data||[]);C(rs[2].data||[]);}catch(e){M(e.message);}}
 useEffect(()=>{load();},[]);
 const [newName,NN]=useState(''),[factor,F]=useState(''),[existing,EX]=useState(''),[unitOpen,SO]=useState(false);
 const [view,SV]=useState('cards'),[search,SS]=useState(''),[creating,SC]=useState(false),[resourceName,SR]=useState(''),[resourceType,ST]=useState('other'),[baseUnit,SB]=useState(''),[customUnit,SU]=useState('');
 async function createResource(e){e.preventDefault();if(busy)return;B(true);M('');try{let target=units.find(u=>u.id===baseUnit);if(!target){const name=customUnit.trim();if(!name)throw new Error('กรุณากำหนดหน่วย');target=units.find(u=>u.name===name);if(!target){const res=await db.from('inventory_units').insert({name,dimension:'custom'}).select().single();if(res.error)throw res.error;target=res.data;}}if(!target.active)throw new Error('หน่วยถูกปิดใช้งาน');const res=await db.rpc('create_inventory_resource',{p_name:resourceName.trim(),p_type:resourceType,p_base_unit_id:target.id});if(res.error)throw res.error;await load();I(res.data);V(target.id);SR('');SC(false);M('เพิ่มรายการสำเร็จ');}catch(e){M(e.message);}finally{B(false);}}
 const visible=rows.filter(r=>r.name.toLowerCase().includes(search.toLowerCase()));
 const low=r=>r.alert_enabled&&r.stock_quantity!=null&&Number(r.stock_quantity)<=Number(r.low_stock_quantity);
 const amount=r=>{const uid=r.display_unit_id||r.base_unit_id;const factor=conversions.find(c=>c.resource_id===r.id&&c.unit_id===uid)?.base_quantity||1;return r.stock_quantity==null?'ยังไม่กำหนด':`${Number(Number(r.stock_quantity)/Number(factor)).toLocaleString('th-TH',{maximumFractionDigits:8})} ${units.find(u=>u.id===uid)?.name||''}`;};
 const pick=r=>{I(r.id);V('');EX('');NN('');F('');};
 const selected=rows.find(r=>r.id===id);
 const baseName=units.find(u=>u.id===selected?.base_unit_id)?.name||'';
 async function addUnit(e){e.preventDefault();if(busy||!selected||!Number.isFinite(Number(factor))||Number(factor)<=0)return;B(true);M('');try{let target=units.find(u=>u.id===existing);if(!target){const name=newName.trim();if(!name)throw new Error('กรอกชื่อหน่วย');target=units.find(u=>u.name===name);if(!target){const result=await db.from('inventory_units').insert({name,dimension:'custom'}).select().single();if(result.error)throw result.error;target=result.data;}}if(!target.active)throw new Error('หน่วยนี้ถูกปิดใช้งาน');if(conversions.some(c=>c.resource_id===id&&c.unit_id===target.id))throw new Error('มีหน่วยนี้แล้ว');const {error}=await db.from('inventory_unit_conversions').insert({resource_id:id,unit_id:target.id,base_quantity:Number(factor)});if(error)throw error;await load();V(target.id);NN('');EX('');F('');M('เพิ่มหน่วยสำเร็จ');}catch(e){M(e.message);}finally{B(false);}}
 const choices=conversions.filter(c=>c.resource_id===id&&units.some(u=>u.id===c.unit_id&&u.active));
 const standard={'กรัม':1,'ขีด':100,'กิโลกรัม':1000,'มิลลิลิตร':1,'ซีซี':1,'ลิตร':1000};
 const base=units.find(u=>u.id===selected?.base_unit_id);
 const autoUnits=units.filter(u=>u.active&&base&&['mass','volume'].includes(base.dimension)&&u.dimension===base.dimension&&standard[u.name]&&standard[base.name]&&!choices.some(c=>c.unit_id===u.id));
 async function addStandard(u){if(busy||!selected)return;B(true);M('');try{const {error}=await db.from('inventory_unit_conversions').insert({resource_id:id,unit_id:u.id,base_quantity:standard[u.name]/standard[base.name]});if(error)throw error;await load();V(u.id);M('เพิ่มหน่วยสำเร็จ');}catch(e){M(e.message);}finally{B(false);}}
 const preview=Number(qty)*Number(choices.find(c=>c.unit_id===unit)?.base_quantity||0);
 const fieldStyle={padding:10,border:'1px solid #d8c8c0',borderRadius:8,width:'100%',boxSizing:'border-box'};
 async function save(e){e.preventDefault();if(busy||!id||!unit||!qty||!Number.isFinite(Number(qty))||Number(qty)===0||(kind!=='adjustment'&&Number(qty)<0)||(kind==='stock_in'&&(!cost.trim()||!Number.isFinite(Number(cost))))||!window.confirm('ยืนยันบันทึกการเปลี่ยนแปลงสต็อก?'))return;B(true);M('');try{const {error}=await db.rpc('change_inventory_stock',{p_resource_id:id,p_unit_id:unit,p_quantity:Number(qty),p_kind:kind,p_total_cost:kind==='stock_in'?Number(cost):null,p_note:note||null});if(error)throw error;Q('');K('');N('');M('บันทึกสำเร็จ');await load();}catch(e){M(e.message);}finally{B(false);}}
 return <section><h2>จัดการสต็อกเพิ่มเติม</h2><div style={{display:'flex',flexWrap:'wrap',gap:8,marginBottom:16}}><button onClick={()=>SC(!creating)} style={{background:'#941c24',color:'white'}}>+ เพิ่มวัตถุดิบ / บรรจุภัณฑ์</button><button onClick={load}>รีเฟรช</button></div><div style={{display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(120px,1fr))',gap:10,marginBottom:16}}>{[['ทั้งหมด',rows.length],['แจ้งเตือน',rows.filter(low).length],['หมดสต็อก',rows.filter(r=>r.stock_quantity!=null&&Number(r.stock_quantity)===0).length],['ยังไม่กำหนด',rows.filter(r=>r.stock_quantity==null).length]].map(([label,n])=><div key={label} style={{padding:14,border:'1px solid #e5d5ce',borderRadius:12,background:'#fff8f4'}}>{label}<h2>{n}</h2></div>)}</div>{creating&&<form onSubmit={createResource} style={{display:'grid',gap:10,padding:16,border:'1px solid #e5d5ce',borderRadius:12,marginBottom:16}}><h3>เพิ่มรายการในคลัง</h3><label>ชื่อรายการ<input required maxLength={200} value={resourceName} onChange={e=>SR(e.target.value)}/></label><label>ประเภท<select value={resourceType} onChange={e=>ST(e.target.value)}><option value="other">วัตถุดิบสำหรับผลิต / อื่น ๆ</option><option value="packaging">บรรจุภัณฑ์</option></select></label><label>หน่วยหลัก<select value={baseUnit} onChange={e=>SB(e.target.value)}><option value="">กำหนดหน่วยเอง</option>{units.filter(u=>u.active).map(u=><option key={u.id} value={u.id}>{u.name}</option>)}</select></label>{!baseUnit&&<input required maxLength={80} placeholder="ชื่อหน่วยหลัก" value={customUnit} onChange={e=>SU(e.target.value)}/>}<button disabled={busy||!resourceName.trim()}>บันทึกรายการใหม่</button></form>}<div style={{display:'flex',flexWrap:'wrap',gap:8,marginBottom:12}}><input placeholder="ค้นหาวัตถุดิบ" value={search} onChange={e=>SS(e.target.value)}/><select value={view} onChange={e=>SV(e.target.value)}><option value="cards">การ์ด</option><option value="table">ตาราง</option><option value="compact">กะทัดรัด</option><option value="category">แยกหมวดหมู่</option><option value="dashboard">แดชบอร์ด</option><option value="gallery">แกลเลอรี</option><option value="warehouse">คลังสินค้า</option><option value="quick">แก้ไขด่วน</option><option value="board">กระดานสถานะ</option><option value="split">แบ่งหน้าจอ</option></select></div>{['table','warehouse','quick'].includes(view)?<div style={{overflowX:'auto'}}><table style={{width:'100%',textAlign:'left'}}><thead><tr><th>รายการ</th><th>คงเหลือ</th><th>สถานะ</th>{view==='warehouse'&&<><th>แจ้งเตือนเมื่อเหลือ (หน่วยหลัก)</th><th>ต้นทุนต่อหน่วยหลัก</th></>}<th>จัดการ</th></tr></thead><tbody>{visible.map(r=><tr key={r.id}><td>{r.name}</td><td>{amount(r)}</td><td>{low(r)?'สต็อกต่ำ':r.stock_quantity==null?'ยังไม่กำหนด':'ปกติ'}</td>{view==='warehouse'&&<><td>{r.low_stock_quantity}</td><td>{r.cost_per_base_unit??'ไม่ทราบ'}</td></>}<td><button type="button" onClick={()=>{pick(r);if(view==='quick'){T('stock_in');Q('');K('');}}}>{view==='quick'?'เติมสต็อก':'เลือก'}</button></td></tr>)}</tbody></table></div>:['category','board','dashboard'].includes(view)?<div style={{display:'grid',gap:12,gridTemplateColumns:view==='board'?'repeat(auto-fit,minmax(150px,1fr))':'1fr'}}>{(view==='category'?[...new Set(visible.map(r=>r.resource_type))].map(t=>[({ingredient:'วัตถุดิบ',product:'สินค้า',soup:'น้ำซุป',sauce:'น้ำจิ้ม',seasoning:'เครื่องปรุง',packaging:'บรรจุภัณฑ์',other:'อื่น ๆ'})[t]||t,visible.filter(r=>r.resource_type===t)]):[['หมดสต็อก',visible.filter(r=>r.stock_quantity!=null&&Number(r.stock_quantity)===0)],['สต็อกต่ำ',visible.filter(r=>low(r)&&Number(r.stock_quantity)>0)],['ยังไม่กำหนด',visible.filter(r=>r.stock_quantity==null)],['ปกติ',visible.filter(r=>r.stock_quantity!=null&&Number(r.stock_quantity)>0&&!low(r))]]).map(([label,items])=><div key={label} style={{border:'1px solid #ddd',padding:12,borderRadius:10}}><h3>{label} ({items.length})</h3>{view==='dashboard'&&<progress max={Math.max(visible.length,1)} value={items.length}/ >}{items.map(r=><p key={r.id}><button type="button" onClick={()=>pick(r)}>{r.name}</button> {amount(r)}</p>)}</div>)}</div>:<div style={{display:'grid',gridTemplateColumns:['cards','gallery','split'].includes(view)?'repeat(auto-fit,minmax(150px,1fr))':'1fr',gap:10,marginBottom:20}}>{visible.map(r=><div key={r.id} style={{padding:view==='compact'?5:12,border:'1px solid #e5d5ce',borderRadius:10,background:id===r.id?'#fff0e5':'white'}}>{view==='gallery'&&<div style={{fontSize:36,textAlign:'center',background:'#fff1e7'}}> {r.resource_type==='packaging'?'📦':r.resource_type==='soup'?'🍲':'🥣'} </div>}<strong>{r.name}</strong><span style={{color:low(r)?'#b91c1c':'inherit',display:view==='compact'?'inline':'block'}}> {amount(r)} {low(r)?' • สต็อกต่ำ':''}</span><button type="button" onClick={()=>pick(r)}>จัดการ</button></div>)}{view==='split'&&<div style={{padding:12,border:'1px solid #ddd'}}><h3>รายละเอียดรายการที่เลือก</h3>{selected?<><p>{selected.name}</p><p>{amount(selected)}</p><p>ต้นทุนต่อหน่วยหลัก: {selected.cost_per_base_unit??'ไม่ทราบ'}</p><p>ใช้ฟอร์มด้านล่างเพื่อบันทึกสต็อก</p></>:<p>เลือกรายการ</p>}</div>}</div>}<form onSubmit={save} style={{display:"grid",gap:12,maxWidth:520}}><h3>บันทึกสต็อก</h3><select required value={id} onChange={e=>{I(e.target.value);V('');EX('');NN('');F('');}}><option value="">เลือกรายการ</option>{rows.filter(r=>r.active&&!r.ingredient_id&&!r.product_id).map(r=><option key={r.id} value={r.id}>{r.name}</option>)}</select><div><strong>เลือกหน่วยที่ซื้อหรือใช้</strong><div style={{display:'flex',flexWrap:'wrap',gap:8,marginTop:8}}>{choices.map(c=><button key={c.unit_id} type="button" aria-pressed={unit===c.unit_id} onClick={()=>V(c.unit_id)} style={{background:unit===c.unit_id?'#941c24':'white',color:unit===c.unit_id?'white':'#333'}}>{units.find(u=>u.id===c.unit_id)?.name}</button>)}</div></div><select value={kind} onChange={e=>T(e.target.value)}><option value="stock_in">เติมสต็อก</option><option value="stock_out">เบิก</option><option value="waste">ของเสีย</option><option value="adjustment">ปรับเพิ่ม/ลด</option></select><label>ปริมาณ<input style={fieldStyle} required type="number" min={kind==='adjustment'?undefined:0.00000001} step="any" value={qty} onChange={e=>Q(e.target.value)}/></label>{unit&&qty&&Number.isFinite(preview)&&<p style={{background:'#fff1e7',padding:12,borderRadius:8}}>ปริมาณตามหน่วยหลัก: {preview.toLocaleString('th-TH',{maximumFractionDigits:8})} {baseName}</p>}{kind==='stock_in'&&<label>ต้นทุนซื้อรวม<input required type="number" min="0" step="any" value={cost} onChange={e=>K(e.target.value)}/></label>}<label>หมายเหตุ<input required={kind!=='stock_in'} value={note} onChange={e=>N(e.target.value)}/></label><button disabled={busy}>บันทึก</button></form>{selected&&<div style={{marginTop:20,padding:16,border:'1px solid #e5d5ce',borderRadius:12}}><h3>หน่วยของ {selected.name}</h3><p>หน่วยหลัก: {baseName} (ไม่เปลี่ยนยอดสต็อกเดิม)</p><div style={{overflowX:'auto'}}><table style={{width:'100%',textAlign:'left'}}><thead><tr><th>หน่วย</th><th>ปริมาณต่อ 1 หน่วย</th></tr></thead><tbody>{choices.map(c=><tr key={c.unit_id}><td>{units.find(u=>u.id===c.unit_id)?.name}</td><td>{Number(c.base_quantity).toLocaleString('th-TH',{maximumFractionDigits:8})} {baseName}</td></tr>)}</tbody></table></div>{autoUnits.length>0&&<div><h4>หน่วยมาตรฐาน (แปลงให้อัตโนมัติ)</h4>{autoUnits.map(u=><button key={u.id} type="button" disabled={busy} onClick={()=>addStandard(u)}>+ {u.name}</button>)}</div>}<button type="button" onClick={()=>SO(!unitOpen)} style={{marginTop:12}}>{unitOpen?'ปิดการเพิ่มหน่วย':'+ เพิ่มหน่วยพิเศษ'}</button>{unitOpen&&<form onSubmit={addUnit} style={{display:'grid',gap:12,marginTop:12}}><label>ซื้อมาเป็น<select style={fieldStyle} value={existing} onChange={e=>EX(e.target.value)}><option value="">กำหนดชื่อเอง</option>{units.filter(u=>u.active&&!choices.some(c=>c.unit_id===u.id)&&!autoUnits.some(a=>a.id===u.id)).map(u=><option key={u.id} value={u.id}>{u.name}</option>)}</select></label>{!existing&&<input style={fieldStyle} required maxLength={80} value={newName} onChange={e=>NN(e.target.value)} placeholder="เช่น ขวด หรือ ลัง"/>}<label>1 {existing?units.find(u=>u.id===existing)?.name:newName||'หน่วยใหม่'} มีปริมาณเท่าไรในหน่วย {baseName}<input style={fieldStyle} required type="number" min="0.00000001" step="any" value={factor} onChange={e=>F(e.target.value)}/></label>{Number(factor)>0&&<p>ตัวอย่าง: ซื้อ 3 หน่วย = {(3*Number(factor)).toLocaleString('th-TH')} {baseName}</p>}<button disabled={busy}>บันทึกหน่วยใหม่</button></form>}</div>}<p role="status">{msg}</p></section>;
}

function OwnerSetupPanel({db,mode}) {
 const [data,D]=useState({}),[msg,M]=useState(''),[busy,B]=useState(false),[edit,E]=useState(''),[name,N]=useState(''),[category,C]=useState(''),[newCategory,NC]=useState(''),[unit,U]=useState('ชิ้น'),[price,P]=useState(''),[image,IM]=useState(''),[photoBusy,PB]=useState(false),[active,A]=useState(false),[date,DT]=useState(new Date().toLocaleDateString('sv-SE',{timeZone:'Asia/Bangkok'})),[note,NT]=useState(''),[output,OUT]=useState(''),[parts,PS]=useState([]),[batches,BA]=useState('1');
 const tables=mode==='catalog'?['product_categories','products']:mode==='expenses'?['expense_categories','shop_expenses']:['inventory_resources','inventory_units','inventory_recipes','inventory_recipe_parts'];
 async function load(){const results=await Promise.all(tables.map(t=>db.from(t).select('*').limit(1000)));for(const r of results)if(r.error)throw r.error;D(Object.fromEntries(tables.map((t,i)=>[t,results[i].data||[]])));}
 useEffect(()=>{load().catch(e=>M(e.message));},[]);
 async function run(fn){if(busy)return;B(true);M('');try{await fn();await load();M('บันทึกสำเร็จ');}catch(e){M(e.message||String(e));}finally{B(false);}}
 async function check(q){const r=await q;if(r.error)throw r.error;return r.data;}
 const field={display:'block',width:'100%',padding:10,boxSizing:'border-box',border:'1px solid #dbcac3',borderRadius:8};
 const red={background:'#a71920',color:'white',fontWeight:600};
 const form={display:'grid',gap:12,maxWidth:650,padding:16,border:'1px solid #e5d5ce',borderRadius:12};
 const list=t=>data[t]||[];
 const resources=list('inventory_resources').filter(r=>r.active&&!r.ingredient_id&&!r.product_id);
 const label=r=>r.name+' ('+(list('inventory_units').find(u=>u.id===r.base_unit_id)?.name||'หน่วยหลัก')+')';
 const cats=list(mode==='catalog'?'product_categories':'expense_categories');
 function reset(){E('');N('');C('');P('');IM('');A(false);NT('');OUT('');PS([]);}
 return <section><h2>{mode==='catalog'?'สินค้าและหมวดหมู่':mode==='expenses'?'บันทึกค่าใช้จ่าย':'จัดการสูตรผลิต'}</h2><button type="button" onClick={()=>run(async()=>{})}>รีเฟรช</button><p role="status" aria-live="polite">{msg}</p>
 {mode!=='recipes'&&<form style={form} onSubmit={e=>{e.preventDefault();run(async()=>{await check(db.from(mode==='catalog'?'product_categories':'expense_categories').insert({name:newCategory.trim()}));NC('');});}}><strong>เพิ่มหมวดหมู่</strong><input style={field} required value={newCategory} onChange={e=>NC(e.target.value)} placeholder="ชื่อหมวดหมู่"/><button style={red} disabled={busy||!newCategory.trim()}>เพิ่มหมวดหมู่</button></form>}
 {mode==='catalog'&&<><p>รายการสินค้าแบบขายเป็นหน่วย (ยังไม่เปิดขายผ่านหน้าลูกค้าในชุดนี้)</p><form style={form} onSubmit={e=>{e.preventDefault();run(async()=>{const row={name:name.trim(),category_id:category||null,unit_name:unit.trim(),price:Number(price),image_url:image.trim()||null,is_available:active};if(edit)await check(db.from('products').update(row).eq('id',edit).select('id').single());else await check(db.from('products').insert(row));reset();});}}><h3>{edit?'แก้ไขสินค้า':'เพิ่มสินค้า'}</h3><label>ชื่อสินค้า<input style={field} required value={name} onChange={e=>N(e.target.value)}/></label><label>หมวดหมู่<select style={field} value={category} onChange={e=>C(e.target.value)}><option value="">ไม่ระบุ</option>{cats.map(c=><option key={c.id} value={c.id}>{c.name}</option>)}</select></label><label>หน่วยขาย<input style={field} required value={unit} onChange={e=>U(e.target.value)}/></label><label>ราคาต่อหน่วย (บาท)<input style={field} required type="number" min="0" step="0.01" value={price} onChange={e=>P(e.target.value)}/></label><div><label>รูปสินค้า (ไม่บังคับ)<input style={field} type="file" accept="image/jpeg,image/png,image/webp" disabled={busy||photoBusy} onChange={async e=>{const f=e.target.files?.[0];e.target.value='';if(!f)return;PB(true);try{if(!['image/jpeg','image/png','image/webp'].includes(f.type)||f.size>15000000)throw Error('เลือกรูป JPG, PNG หรือ WebP ไม่เกิน 15 MB');const bitmap=await createImageBitmap(f);try{const scale=Math.min(1,800/Math.max(bitmap.width,bitmap.height));const canvas=document.createElement('canvas');canvas.width=Math.max(1,Math.round(bitmap.width*scale));canvas.height=Math.max(1,Math.round(bitmap.height*scale));const ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bitmap,0,0,canvas.width,canvas.height);const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg',0.8));if(!blob)throw Error('แปลงรูปไม่สำเร็จ');const path=crypto.randomUUID()+'.jpg';await check(db.storage.from('product-images').upload(path,blob,{contentType:'image/jpeg',upsert:false}));IM(db.storage.from('product-images').getPublicUrl(path).data.publicUrl);M('อัปโหลดรูปสำเร็จ กรุณาบันทึกสินค้า');}finally{bitmap.close();}}catch(err){M(err.message||String(err));}finally{PB(false);}}}/></label>{photoBusy&&<p>กำลังอัปโหลดรูป...</p>}{image&&<div><img src={image} alt="ตัวอย่างรูปสินค้า" style={{width:140,height:140,objectFit:'cover',borderRadius:8}}/><button type="button" disabled={photoBusy||busy} onClick={()=>IM('')}>เอารูปออก</button></div>}</div><label><input type="checkbox" checked={active} onChange={e=>A(e.target.checked)}/> เปิดใช้งานสินค้า</label><button style={red} disabled={busy||photoBusy||!name.trim()||!unit.trim()}>บันทึกสินค้า</button><button type="button" onClick={reset}>ล้างฟอร์ม</button></form>{list('products').map(r=><div key={r.id} style={{padding:12,borderBottom:'1px solid #ddd'}}><>{r.image_url&&<img src={r.image_url} alt={r.name} loading="lazy" style={{width:64,height:64,objectFit:'cover',borderRadius:8,verticalAlign:'middle',marginRight:8}}/>}<strong>{r.name}</strong></> · {r.price} บาท/{r.unit_name} · {r.is_available?'เปิด':'ปิด'} <button onClick={()=>{E(r.id);N(r.name);C(r.category_id||'');U(r.unit_name);P(String(r.price));IM(r.image_url||'');A(r.is_available);}}>แก้ไข</button></div>)}</>}
 {mode==='expenses'&&<><form style={form} onSubmit={e=>{e.preventDefault();run(async()=>{await check(db.from('shop_expenses').insert({category_id:category,expense_date:date,amount:Number(price),note:note.trim()}));P('');NT('');});}}><h3>เพิ่มค่าใช้จ่าย</h3><label>วันที่<input style={field} required type="date" value={date} onChange={e=>DT(e.target.value)}/></label><label>หมวดหมู่<select style={field} required value={category} onChange={e=>C(e.target.value)}><option value="">เลือกหมวดหมู่</option>{cats.map(c=><option key={c.id} value={c.id}>{c.name}</option>)}</select></label><label>จำนวนเงิน<input style={field} required type="number" min="0.01" step="0.01" value={price} onChange={e=>P(e.target.value)}/></label><label>หมายเหตุ<input style={field} value={note} onChange={e=>NT(e.target.value)}/></label><button style={red} disabled={busy}>บันทึกค่าใช้จ่าย</button></form><p>ไม่บันทึกต้นทุนวัตถุดิบที่รวมในต้นทุนขายซ้ำเป็นค่าใช้จ่าย</p>{list('shop_expenses').slice().sort((a,b)=>b.expense_date.localeCompare(a.expense_date)).map(r=><p key={r.id}>{r.expense_date} · {cats.find(c=>c.id===r.category_id)?.name} · {r.amount} บาท · {r.note}</p>)}</>}
 {mode==='recipes'&&<><p>สร้างสูตรในหน่วยหลักของคลังสต็อกเพิ่มเติม ก่อนผลิตต้องมีสต็อกและต้นทุนส่วนผสมครบ</p><form style={form} onSubmit={e=>{e.preventDefault();run(async()=>{if(!parts.length||new Set(parts.map(p=>p.resource_id)).size!==parts.length||parts.some(p=>!p.resource_id||p.resource_id===output||!(Number(p.base_quantity)>0)))throw Error('ตรวจสอบส่วนผสมและปริมาณ ไม่ให้ซ้ำหรือใช้ผลผลิตเป็นส่วนผสม');const row={name:name.trim(),output_resource_id:output,output_quantity:Number(price),parts:parts.map(p=>({...p,base_quantity:Number(p.base_quantity)}))};await check(db.rpc('save_inventory_recipe_302',{p_recipe_id:edit||null,p_recipe:row}));reset();});}}><h3>{edit?'แก้ไขสูตร':'สร้างสูตร'}</h3><label>ชื่อสูตร<input style={field} required value={name} onChange={e=>N(e.target.value)}/></label><label>ผลผลิต<select style={field} required value={output} onChange={e=>OUT(e.target.value)}><option value="">เลือกผลผลิต</option>{resources.map(r=><option key={r.id} value={r.id}>{label(r)}</option>)}</select></label><label>ปริมาณผลผลิต (หน่วยหลัก)<input style={field} required type="number" min="0.00000001" step="any" value={price} onChange={e=>P(e.target.value)}/></label>{parts.map((p,i)=><div key={i}><select style={field} required value={p.resource_id} onChange={e=>PS(old=>old.map((x,j)=>j===i?{...x,resource_id:e.target.value}:x))}><option value="">เลือกส่วนผสม</option>{resources.filter(r=>r.id!==output).map(r=><option key={r.id} value={r.id}>{label(r)}</option>)}</select><input style={field} required type="number" min="0.00000001" step="any" placeholder="ปริมาณหน่วยหลัก" value={p.base_quantity} onChange={e=>PS(old=>old.map((x,j)=>j===i?{...x,base_quantity:e.target.value}:x))}/><button type="button" onClick={()=>PS(old=>old.filter((x,j)=>j!==i))}>ลบส่วนผสม</button></div>)}<button type="button" onClick={()=>PS(old=>[...old,{resource_id:'',base_quantity:''}])}>+ เพิ่มส่วนผสม</button><button style={red} disabled={busy||!name.trim()}>บันทึกสูตร</button><button type="button" onClick={reset}>ล้างฟอร์ม</button></form><label>จำนวนเท่าของสูตร<input style={field} type="number" min="0.00000001" step="any" value={batches} onChange={e=>BA(e.target.value)}/></label>{list('inventory_recipes').map(r=><div key={r.id} style={{padding:12,borderBottom:'1px solid #ddd'}}><strong>{r.name}</strong> · {r.output_quantity} หน่วยหลัก <button onClick={()=>{E(r.id);N(r.name);OUT(r.output_resource_id);P(String(r.output_quantity));PS(list('inventory_recipe_parts').filter(p=>p.recipe_id===r.id).map(p=>({resource_id:p.resource_id,base_quantity:String(p.base_quantity)})));}}>แก้ไข</button> <button style={red} disabled={busy||!(Number(batches)>0)||!r.active} onClick={()=>{if(window.confirm('ยืนยันผลิต '+r.name+' จำนวน '+batches+' เท่าของสูตร?'))run(()=>check(db.rpc('produce_inventory_recipe',{p_recipe_id:r.id,p_batches:Number(batches)})));}}>บันทึกการผลิต</button></div>)}</>}
 </section>;
}


function SalesConfigurationPanel({db}) {
 const fields = [ ['weighted_sales','ขายหม่าล่าแบบชั่งน้ำหนัก'], ['product_sales','ขายสินค้าทั่วไป'], ['product_only','สั่งเฉพาะสินค้าทั่วไป'], ['mixed_sales','สั่งหม่าล่ารวมกับสินค้าอื่น'], ['show_images','แสดงรูปสินค้า'], ['pos_enabled','ระบบ POS หน้าร้าน'], ['customer_display','หน้าจอแสดงผลลูกค้า'] ];
 const [config,setConfig]=useState(null);
 const [busy,setBusy]=useState(false);
 const [message,setMessage]=useState('');
 async function load(){setBusy(true);setMessage('');try{const {data,error}=await db.from('sales_configuration').select('*').eq('id',1).single();if(error)throw error;setConfig(data);}catch(e){setMessage(e.message);}finally{setBusy(false);}}
 useEffect(()=>{load();},[]);
 async function save(){if(!config||busy)return;setBusy(true);setMessage('');try{const patch=Object.fromEntries(fields.map(([k])=>[k,config[k]===true]));const {data,error}=await db.from('sales_configuration').update(patch).eq('id',1).select().single();if(error)throw error;setConfig(data);setMessage('บันทึกการตั้งค่าล่วงหน้าแล้ว');}catch(e){setMessage(e.message);}finally{setBusy(false);}}
 return <section className="panel"><h2>ตั้งค่าการขาย</h2><p>การขายหม่าล่าและรูปวัตถุดิบมีผลกับหน้าลูกค้า ส่วนสินค้าทั่วไปและ POS ยังเป็นการตั้งค่าล่วงหน้า</p><button type="button" disabled={busy} onClick={load}>โหลดการตั้งค่า</button>{config&&<><div style={{display:'grid',gap:12,margin:'16px 0'}}>{fields.map(([k,label])=><label key={k} style={{display:'flex',alignItems:'center',gap:12,padding:12,border:'1px solid #ddd',borderRadius:8}}><input type="checkbox" style={{width:20,height:20}} disabled={busy} checked={config[k]===true} onChange={e=>setConfig(prev=>({...prev,[k]:e.target.checked}))}/>{label}</label>)}</div><button type="button" className="primary" disabled={busy} onClick={save}>{busy?'กำลังบันทึก...':'บันทึกการตั้งค่า'}</button></>}<p role="status">{message}</p><p>ราคา หน่วยขาย หมวดหมู่ และรูปภาพรายสินค้า: ปรับในเมนูสินค้าและหมวดหมู่</p><SignageSettings/></section>;
}

function printOrderDocument(r, kitchen, {width='80',shop='MALA TANG',footer='ขอบคุณที่ใช้บริการ',onError}) {const o=r.orders;if(!o){onError('ไม่พบรายละเอียดออเดอร์');return;}const win=window.open('','_blank','width=500,height=700');if(!win){onError('กรุณาอนุญาตหน้าต่างพิมพ์');return;}const d=win.document;d.title=kitchen?'ใบสั่งอาหาร':'ใบเสร็จ';const style=d.createElement('style');style.textContent=`@page{size:${width}mm auto;margin:3mm}body{font:13px sans-serif;width:${Number(width)-8}mm;margin:0;white-space:pre-wrap;overflow-wrap:anywhere}h2{text-align:center;font-size:17px}p{margin:5px 0}hr{border:0;border-top:1px dashed #555}`;d.head.append(style);const line=(t,tag='p')=>{const el=d.createElement(tag);el.textContent=t;d.body.append(el);};const money=v=>Number(v).toFixed(2);line(shop,'h2');line(kitchen?'ใบสั่งอาหาร':'ใบเสร็จรับเงิน','h2');line(o.order_number);line(new Date(r.created_at).toLocaleString('th-TH'));if(r.cashier_name)line('ผู้คิดเงิน: '+r.cashier_name);const items=o.order_items||[], sauces=o.order_sauces||[], bowls=o.order_bowls||[];const item=x=>line(`${x.ingredient_name} ${x.weight_grams} กรัม${kitchen?'':'  '+money(x.price)}`);for(const b of bowls){line(`ชาม ${b.bowl_number} · ${b.cooking_method==='dry'?'แห้ง':b.soup_name||''} · ${b.spice_level||''}`);items.filter(x=>x.bowl_id===b.id).forEach(item);sauces.filter(x=>x.bowl_id===b.id).forEach(x=>line('น้ำจิ้ม: '+x.sauce_name+(kitchen?'':' '+money(x.price))));if(b.bowl_note)line('หมายเหตุ: '+b.bowl_note);}items.filter(x=>!bowls.some(b=>b.id===x.bowl_id)).forEach(item);sauces.filter(x=>!bowls.some(b=>b.id===x.bowl_id)).forEach(x=>line('น้ำจิ้ม: '+x.sauce_name+(kitchen?'':' '+money(x.price))));(o.order_product_items||[]).forEach(x=>{line(`${x.product_name} × ${x.quantity}${kitchen?'':'  '+money(Number(x.quantity)*Number(x.unit_price))}`);if(x.note)line('หมายเหตุ: '+x.note);});if(!kitchen){d.body.append(d.createElement('hr'));line('ยอดรับชำระ '+money(r.amount)+' บาท');line(r.method==='cash'?'เงินสด':'PromptPay');if(r.method==='cash'&&!r.online){line('รับ '+money(r.received));line('ทอน '+money(r.change_amount));}line(footer);}win.focus();win.print();}

function PosReceiptHistory({db}){
 const [rows,R]=useState([]),[msg,M]=useState(''),[width,W]=useState('80'),[shop,S]=useState('MALA TANG'),[footer,F]=useState('ขอบคุณที่ใช้บริการ');
 async function load(){try{const fields='order_number,total_amount,order_items(ingredient_name,weight_grams,price,bowl_id),order_bowls(id,bowl_number,soup_name,spice_level,bowl_note,cooking_method),order_sauces(bowl_id,sauce_name,price),order_product_items(product_name,quantity,unit_price,note)';const [q,p]=await Promise.all([db.from('pos_receipts').select('*,orders('+fields+')').order('created_at',{ascending:false}).limit(100),db.from('orders').select('id,payment_method,cod_payment_type,payment_confirmed_at,created_at,'+fields).eq('payment_status','paid').is('cancelled_at',null).order('created_at',{ascending:false}).limit(100)]);if(q.error)throw q.error;if(p.error)throw p.error;const receipts=q.data||[];const ids=new Set(receipts.map(r=>r.order_id));const online=(p.data||[]).filter(o=>!ids.has(o.id)).map(o=>({order_id:o.id,orders:o,amount:o.total_amount,method:o.payment_method==='cod'?o.cod_payment_type:o.payment_method,created_at:o.payment_confirmed_at||o.created_at,cashier_name:'รับเงินผ่านระบบออเดอร์',online:true}));R([...receipts,...online].sort((a,b)=>new Date(b.created_at)-new Date(a.created_at)).slice(0,100));M('');}catch(e){M(e.message);}}
 useEffect(()=>{load();},[]);

 return <section style={{border:'1px solid #ddd',padding:16,borderRadius:12}}><h3>ใบเสร็จและประวัติรับเงินทุกช่องทาง</h3><label>กระดาษ<select value={width} onChange={e=>W(e.target.value)}><option value="58">58 มม.</option><option value="80">80 มม.</option></select></label><label>ชื่อร้านบนใบเสร็จ<input value={shop} onChange={e=>S(e.target.value)}/></label><label>ข้อความท้ายใบเสร็จ<input value={footer} onChange={e=>F(e.target.value)}/></label><button type="button" onClick={load}>โหลดประวัติล่าสุด</button><p role="status">{msg}</p>{rows.map(r=><div key={r.order_id} style={{borderTop:'1px solid #ddd',padding:8}}><strong>{r.orders?.order_number||r.order_id}</strong> · {Number(r.amount).toFixed(2)} บาท · {r.cashier_name}<p>{new Date(r.created_at).toLocaleString('th-TH')}</p><button type="button" onClick={()=>printOrderDocument(r,false,{width,shop,footer,onError:M})}>พิมพ์ใบเสร็จ</button> <button type="button" onClick={()=>printOrderDocument(r,true,{width,shop,footer,onError:M})}>พิมพ์ใบสั่งอาหาร</button></div>)}<p>แสดง 100 รายการล่าสุดที่ชำระแล้ว ทั้งออนไลน์และ POS ไม่เพิ่มยอดขายหรือตัดสต็อกเมื่อพิมพ์</p></section>;
}

function PosPreview({db,userId,cashierName}) {
 const storageKey=`mala-pos-preview-held-v1:${userId}`;
 const [foods,setFoods]=useState([]),[posSoups,setPosSoups]=useState([]),[foodId,setFoodId]=useState(''),[soupId,setSoupId]=useState(''),[posSpice,setPosSpice]=useState(''),[dry,setDry]=useState(null),[saleResult,setSaleResult]=useState(null);
 const [bowlNo,setBowlNo]=useState(1),[bowlMeta,setBowlMeta]=useState({}),[sauceCfg,setSauceCfg]=useState(null),[recipes,setRecipes]=useState([]),[parts,setParts]=useState([]);
 const pendingKey=`mala-pos-pending:${userId}`;
 const [pending,setPending]=useState(()=>{try{return JSON.parse(localStorage.getItem(pendingKey)||'null')}catch{return null}});
 const saleLock=React.useRef(false);
 const [serverBills,setServerBills]=useState([]),[billError,setBillError]=useState('');
 const [qrSale,setQrSale]=useState(null),[newQr,setNewQr]=useState('');
 useEffect(()=>{let live=true;setNewQr('');if(qrSale?.payment_status==='pending')QRCode.toDataURL(promptpayPayload(qrSale.promptpay_id,Number(qrSale.total_amount)),{width:400,margin:4}).then(v=>{if(live)setNewQr(v)}).catch(()=>{});return()=>{live=false}},[qrSale]);
 const [billName,setBillName]=useState('');
 const [storageError,setStorageError]=useState('');
 function readHeld(){try{const v=JSON.parse(localStorage.getItem(storageKey)||'[]');return Array.isArray(v)?v:[];}catch{return [];}}
 const [config,setConfig]=useState(null),[items,setItems]=useState([]),[cart,setCart]=useState([]),[held,setHeld]=useState(readHeld),[grams,setGrams]=useState(''),[cash,setCash]=useState(''),[rate,setRate]=useState(null),[error,setError]=useState('');
 useEffect(()=>{let alive=true; (async()=>{try{const results=await Promise.all([db.from('sales_configuration').select('*').eq('id',1).single(),db.from('products').select('id,name,price,unit_name,is_available').eq('is_available',true),db.from('shop_settings').select('price_per_100g,dry_spice_enabled,dry_spice_levels').eq('id',1).single(),db.from('ingredients').select('id,name,price_per_100g,weight_options').eq('is_available',true),db.from('soups').select('id,name,spice_enabled,spice_levels').eq('is_available',true)]);for(const r of results)if(r.error)throw r.error;if(alive){setConfig(results[0].data);setItems(results[1].data||[]);setRate(Number(results[2].data.price_per_100g));setDry({spice_enabled:results[2].data.dry_spice_enabled,spice_levels:results[2].data.dry_spice_levels});setFoods(results[3].data||[]);setPosSoups(results[4].data||[]);}}catch(e){if(alive)setError(e.message);}})();return()=>{alive=false};},[]);
 function saveHeld(next){try{localStorage.setItem(storageKey,JSON.stringify(next));setHeld(next);setStorageError('');return true;}catch{setStorageError('ไม่สามารถบันทึกบิลพักในเครื่องได้');return false;}}
 useEffect(()=>{let live=true;Promise.all([db.from('sauce_settings').select('*').eq('id',1).single(),db.from('sauce_recipes').select('*').eq('is_available',true),db.from('sauce_ingredients').select('*').eq('is_available',true)]).then(rs=>{if(rs.some(r=>r.error))throw Error('โหลดน้ำจิ้มไม่สำเร็จ');if(live){setSauceCfg(rs[0].data);setRecipes(rs[1].data||[]);setParts(rs[2].data||[]);}}).catch(e=>{if(live)setStorageError(e.message)});return()=>{live=false}},[db]);
 const total=cart.reduce((a,x)=>a+x.cents*x.qty,0), paid=Math.round(Number(cash)*100), money=n=>(n/100).toFixed(2);
 const [online,setOnline]=useState([]),[selectedId,setSelectedId]=useState(''),[onlineError,setOnlineError]=useState(''),[qrImage,setQrImage]=useState('');
 const selected=online.find(o=>o.id===selectedId);
 const [shift,setShift]=useState(null),[receipts,setReceipts]=useState([]),[shiftCash,setShiftCash]=useState(''),[received,setReceived]=useState(''),[posBusy,setPosBusy]=useState(false),[posMsg,setPosMsg]=useState('');
 async function loadPendingBills(id){const {data,error}=await db.rpc('pos_pending_qr_sales',{p_shift:id});if(error){setBillError(error.message);return;}setServerBills(data||[]);setBillError('');}
 useEffect(()=>{if(!shift?.id){setServerBills([]);return;}loadPendingBills(shift.id);},[shift?.id]);
 function recoverBill(b){if(posBusy||saleLock.current||!shift||cart.length|| (pending&&!pending.recovered))return;setPending({p_shift:shift.id,recovered:true});setQrSale(b);setSelectedId('');setSaleResult(null);setPosMsg('เรียกคืนบิล '+b.order_number);}
 async function refreshShift(){const r=await db.from('pos_shifts').select('*').eq('cashier_id',userId).is('closed_at',null).maybeSingle();if(r.error)throw r.error;setShift(r.data);if(r.data){const q=await db.from('pos_receipts').select('*').eq('shift_id',r.data.id);if(q.error)throw q.error;setReceipts(q.data||[]);}else setReceipts([]);}
 useEffect(()=>{refreshShift().catch(e=>setPosMsg(e.message));},[userId]);
 async function posAction(action,args){if(posBusy)return;setPosBusy(true);setPosMsg('');try{const {data,error}=await db.rpc(action,args);if(error)throw error;if(!data)throw Error('ไม่สำเร็จ กรุณาตรวจสอบสถานะ');setPosMsg('บันทึกสำเร็จ');setShiftCash('');setReceived('');await refreshShift();}catch(e){setPosMsg(e.message);}finally{setPosBusy(false);}}
 const cashSales=receipts.filter(r=>r.method==='cash').reduce((n,r)=>n+Number(r.amount),0), qrSales=receipts.filter(r=>r.method==='promptpay').reduce((n,r)=>n+Number(r.amount),0);

 useEffect(()=>{let alive=true;let busy=false;async function load(){if(busy)return;busy=true;try{const {data,error}=await db.rpc('pos_list_pickup_orders');if(error)throw error;if(alive){setOnline(data||[]);setOnlineError('');}}catch(e){if(alive){setOnline([]);setOnlineError(e.message);}}finally{busy=false;}}load();const timer=setInterval(load,5000);return()=>{alive=false;clearInterval(timer);};},[db]);
 const eligible=o=>o&&(!o.acceptance_required||o.accepted_at)&&!['cancelled','completed'].includes(o.order_status)&&['pending','reviewing','paid'].includes(o.payment_status);
 const activeOrder=eligible(selected)?selected:null;
 const qrKey=activeOrder?.payment_method==='promptpay'&&activeOrder.payment_status==='pending'?String(activeOrder.promptpay_snapshot||'')+'|'+activeOrder.total_amount:'';
 useEffect(()=>{let alive=true;setQrImage('');if(qrKey){const [phone,amount]=qrKey.split('|');Promise.resolve().then(()=>QRCode.toDataURL(promptpayPayload(phone,Number(amount)),{width:400,margin:4})).then(url=>{if(alive)setQrImage(url);}).catch(()=>{});}return()=>{alive=false;};},[qrKey]);
 const [displayId]=useState(()=>crypto.randomUUID());
 const [displayOpen,setDisplayOpen]=useState(false);
 const [remoteError,setRemoteError]=useState('');
 const remoteBusy=React.useRef(false), remoteLast=React.useRef(0);
 function displayLink(){const u=new URL(window.location.href);u.search='';u.hash='';u.searchParams.set('pos-display',displayId);return u.toString();}

 function openDisplay(){if(!window.BroadcastChannel){setError('เบราว์เซอร์ไม่รองรับจอลูกค้า');return;}const url=new URL(window.location.href);url.search='';url.hash='';url.searchParams.set('pos-display',displayId);window.open(url.toString(),'mala-customer-'+displayId,'popup,width=1000,height=700,noopener');setDisplayOpen(true);}
 const cartKind=x=>String(x.id).startsWith('weight-')?'weight':'product';
 function allowedCart(next){const w=next.some(x=>cartKind(x)==='weight'),p=next.some(x=>cartKind(x)==='product');return !!config?.pos_enabled&&(!w||config.weighted_sales)&&(!p||config.product_sales)&&(w&&p?config.mixed_sales:p?config.product_only:true);}
 function add(x){if(pending||posBusy)return;const found=cart.find(y=>y.id===x.id);const next=found?cart.map(y=>y.id===x.id?{...y,qty:y.qty+1}:y):[...cart,{...x,qty:1}];if(!allowedCart(next)){setStorageError('รูปแบบการขายนี้ยังไม่ได้เปิดในตั้งค่าการขาย');return;}setStorageError('');setCart(next);}
 const food=foods.find(x=>x.id===foodId), soupChoice=posSoups.find(x=>x.id===soupId), spiceChoice=soupId==='dry'?dry:soupChoice;
 const spiceOptions=spiceChoice?.spice_levels||allSpices;
 const weighted=cart.filter(x=>cartKind(x)==='weight');
 const numbers=[...new Set(weighted.map(x=>x.bowlNo||1))].sort((a,b)=>a-b);
 const meta=bowlMeta[bowlNo]||{};
 function patchMeta(p){if(pending||posBusy)return;setBowlMeta(old=>({...old,[bowlNo]:{...old[bowlNo],...p}}));}
 const cups=n=>bowlMeta[n]?.sauces||[];
 const allCups=numbers.flatMap(cups);
 function cupPrice(c,i){if(Array.isArray(sauceCfg?.cup_prices))return Number(sauceCfg.cup_prices[i]||0);let v=c.type==='recipe'?Number(recipes.find(r=>String(r.id)===String(c.recipe_id))?.price||0):Number(sauceCfg?.custom_cup_price||0)+(c.ingredients||[]).reduce((sum,p)=>sum+Number(parts.find(r=>String(r.id)===String(p.ingredient_id))?.price_per_spoon||0)*Number(p.spoons),0);if(i===0){const m=sauceCfg?.free_cup_mode;if(m==='full_cup'||(m==='recipe_only'&&c.type==='recipe'))return 0;if(m==='base_only'&&c.type==='custom')v-=Number(sauceCfg.custom_cup_price||0);}return Math.round(v*100)/100;}
 const sauceCents=allCups.reduce((n,c,i)=>n+Math.round(cupPrice(c,i)*100),0);
 const saleTotal=total+sauceCents;
 const validBowls=numbers.every(n=>{const m=bowlMeta[n]||{},sp=m.soupId==='dry'?dry:posSoups.find(x=>x.id===m.soupId);return !!sp&&(sp.spice_enabled===false||(sp.spice_levels||allSpices).includes(m.spice));})&&(!allCups.length||(sauceCfg?.is_enabled&&allCups.length<=Number(sauceCfg.max_cups)&&allCups.every(c=>c.type==='recipe'?recipes.some(r=>String(r.id)===String(c.recipe_id)):c.ingredients.length>0&&c.ingredients.length<=Number(sauceCfg.max_ingredient_types)&&c.ingredients.reduce((n,p)=>n+Number(p.spoons),0)>=Number(sauceCfg.min_spoons)&&c.ingredients.reduce((n,p)=>n+Number(p.spoons),0)<=Number(sauceCfg.cup_capacity)&&c.ingredients.every(p=>parts.some(r=>String(r.id)===String(p.ingredient_id)&&p.spoons>0&&p.spoons<=Number(r.max_spoons))))));
 const validWeights=weighted.every(x=>x.ingredientId&&foods.some(f=>f.id===x.ingredientId)&&Number.isInteger(x.grams)&&x.qty===1)&&new Set(weighted.map(x=>(x.bowlNo||1)+":"+x.ingredientId)).size===weighted.length;
 useEffect(()=>{if(!displayOpen||!config?.customer_display||!config?.pos_enabled)return;const channel=new BroadcastChannel('mala-pos-'+displayId);const publish=()=>{const payload=qrSale?{items:cart.map(x=>({name:x.name,qty:x.qty,amount:x.cents*x.qty})),total:Math.round(Number(qrSale.total_amount)*100),cashierName,orderNumber:qrSale.order_number,status:qrSale.payment_status,qr:newQr,online:true}:selectedId?{items:activeOrder?(activeOrder.order_items||[]).map(x=>({name:x.ingredient_name+' '+x.weight_grams+' กรัม',qty:1,amount:Math.round(Number(x.price)*100)})):[],total:activeOrder?Math.round(Number(activeOrder.total_amount)*100):0,paid:null,cashierName,orderNumber:activeOrder?.order_number,bowls:activeOrder?.order_bowls,details:activeOrder?.order_items,sauces:activeOrder?.order_sauces,products:activeOrder?.order_product_items,status:activeOrder?.payment_status,qr:qrKey?qrImage:'',online:true}:{cashierName,items:cart.map(x=>({name:x.name,qty:x.qty,amount:x.cents*x.qty})).concat(sauceCents?[{name:'น้ำจิ้ม',qty:1,amount:sauceCents}]:[]),total:saleTotal,paid:cash!==''&&Number.isFinite(paid)&&paid>=0?paid:null};channel.postMessage(payload);if(!remoteBusy.current&&Date.now()-remoteLast.current>=2000){remoteBusy.current=true;remoteLast.current=Date.now();db.rpc('publish_pos_display',{p_id:displayId,p_payload:JSON.parse(JSON.stringify(payload))}).then(({data,error})=>setRemoteError(error||!data?'เชื่อมจอข้ามเครื่องไม่สำเร็จ':'')).catch(()=>setRemoteError('เชื่อมจอข้ามเครื่องไม่สำเร็จ')).finally(()=>{remoteBusy.current=false;});}};publish();const timer=setInterval(publish,1000);channel.onmessage=publish;return()=>{clearInterval(timer);channel.close();};},[displayOpen,displayId,config,cart,saleTotal,sauceCents,paid,cash,cashierName,selectedId,activeOrder,qrKey,qrImage,qrSale,newQr]);
 async function submitSale(method="cash"){
  if(saleLock.current||posBusy)return;
  let args=pending;if(args?.recovered)return;
  if(!args){
   if(!shift||!cart.length||!allowedCart(cart)||!validWeights||(method==='cash'&&(cash===''||!Number.isFinite(paid)||paid<total))||selectedId)return;
   if(!validBowls||(method==='cash'&&paid<saleTotal)||saleTotal<=0)return;
   if(!window.confirm(method==='promptpay'?'สร้างบิล QR และจองสต็อก?':'ยืนยันรับเงินสด '+money(paid)+' บาท และบันทึกขายจริง?'))return;
   args={p_shift:shift.id,p_key:crypto.randomUUID(),p_bowls:numbers.map(n=>{const m=bowlMeta[n],sp=m.soupId==='dry'?dry:posSoups.find(x=>x.id===m.soupId);return {cooking_method:m.soupId==='dry'?'dry':'soup',...(m.soupId==='dry'?{}:{soup_name:sp.name}),spice_level:sp.spice_enabled===false?null:m.spice,bowl_note:m.note||'',items:weighted.filter(x=>(x.bowlNo||1)===n).map(x=>({ingredient_id:x.ingredientId,weight_grams:x.grams})),sauces:cups(n)}}),p_products:cart.filter(x=>cartKind(x)==='product').map(x=>({product_id:x.id,quantity:x.qty})),p_received:method==='promptpay'?null:paid/100,p_expected_total:saleTotal/100,...(method==='promptpay'?{p_payment_method:'promptpay'}:{})};
   try{localStorage.setItem(pendingKey,JSON.stringify(args));}catch{setPosMsg('ไม่สามารถเก็บรหัสบิลเพื่อป้องกันการขายซ้ำ');return;}setPending(args);
  }
  saleLock.current=true;setPosBusy(true);setPosMsg('');
  try{const {data,error}=await db.rpc('pos_create_sale',args);if(error)throw error;if(!data?.success)throw Error('ไม่พบผลการขาย');if(args.p_payment_method==='promptpay'&&data.payment_status!=='paid'){setQrSale(data);await loadPendingBills(shift.id);setPosMsg('สร้างบิล QR แล้ว ยังไม่ได้รับเงิน');return;}setQrSale(args.p_payment_method==='promptpay'?data:null);setSaleResult(data);localStorage.removeItem(pendingKey);setPending(null);setCart([]);setBowlMeta({});setBowlNo(1);setSoupId('');setPosSpice('');setCash('');setPosMsg('ขายสำเร็จ '+data.order_number);try{await refreshShift();}catch{setPosMsg('ขายสำเร็จ '+data.order_number+' แต่โหลดกะใหม่ไม่สำเร็จ');}}
  catch(e){setPosMsg('ยังไม่ยืนยันผลบิล: '+e.message+' — ตรวจสอบประวัติและลองส่งบิลเดิม ห้ามสร้างบิลซ้ำ');}finally{saleLock.current=false;setPosBusy(false);}
 }
 async function attachPosSlip(file){
 if(!file||saleLock.current||posBusy||!qrSale||!pending||!shift||shift.id!==pending.p_shift||!['pending','reviewing','rejected'].includes(qrSale.payment_status)||qrSale.slip_mode==='none')return;
 if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>5242880||file.size===0){setPosMsg('เลือก JPG, PNG หรือ WebP ไม่เกิน 5 MB');return;}
 saleLock.current=true;setPosBusy(true);
 try{const {data:{user},error:authError}=await db.auth.getUser();if(authError||!user)throw Error('กรุณาเข้าสู่ระบบใหม่');const path=qrSale.order_id+'/pos/'+user.id+'/'+crypto.randomUUID();const args={p_order:qrSale.order_id,p_shift:shift.id,p_path:path};const up=await db.storage.from('payment-slips').upload(path,file,{upsert:false,contentType:file.type});if(up.error)throw up.error;const attached=await db.rpc('pos_attach_slip',args);if(attached.error||attached.data!==true)throw attached.error||up.error||Error('แนบสลิปไม่สำเร็จ');setQrSale(old=>({...old,payment_status:'reviewing'}));setPosMsg('แนบสลิปแล้ว กรุณาตรวจสอบเงินเข้าจริงก่อนยืนยัน');}catch(e){setPosMsg('แนบสลิปไม่สำเร็จ: '+e.message);}finally{saleLock.current=false;setPosBusy(false);}
 }
 async function confirmQr(){if(saleLock.current||posBusy||!qrSale||!pending||!shift||shift.id!==pending.p_shift)return;if(!window.confirm('ตรวจสอบยอดเงินเข้าบัญชีจริงแล้ว '+qrSale.total_amount+' บาท ใช่หรือไม่?'))return;saleLock.current=true;setPosBusy(true);try{const {data,error}=await db.rpc('pos_confirm_qr_sale',{p_order:qrSale.order_id,p_shift:shift.id,p_verified:true});if(error||data!==true)throw error||Error('ยังไม่ยืนยัน');setQrSale({...qrSale,payment_status:'paid'});setSaleResult(qrSale);localStorage.removeItem(pendingKey);setPending(null);setCart([]);setBowlMeta({});setCash('');setPosMsg('รับเงินสำเร็จ');await refreshShift();await loadPendingBills(shift.id);}catch(e){setPosMsg('ตรวจสอบสถานะบิลเดิมก่อนลองอีกครั้ง: '+e.message)}finally{saleLock.current=false;setPosBusy(false)}}
 async function cancelQr(){
  if(saleLock.current||posBusy||!qrSale||qrSale.payment_status!=='pending'||!pending||!shift||shift.id!==pending.p_shift)return;
  const reason=window.prompt('เหตุผลที่ยกเลิกบิล (1–300 ตัวอักษร)');
  if(!reason||!reason.trim()||reason.trim().length>300)return;
  if(!window.confirm('ตรวจสอบบัญชีแล้วว่าไม่มีเงินเข้าจริง และลูกค้าหยุดสแกน QR แล้ว ใช่หรือไม่?'))return;
  saleLock.current=true;setPosBusy(true);setNewQr('');
  try{const {data,error}=await db.rpc('pos_cancel_qr_sale',{p_order:qrSale.order_id,p_shift:shift.id,p_reason:reason.trim(),p_verified_unpaid:true});if(error||data!==true)throw error||Error('ยกเลิกไม่สำเร็จ');setQrSale(null);setSelectedId('');setSaleResult(null);setPending(null);setCart([]);setBowlMeta({});setBowlNo(1);setSoupId('');setPosSpice('');setCash('');localStorage.removeItem(pendingKey);setPosMsg('ยกเลิกบิลและคืนสต็อกสำเร็จ');await refreshShift();await loadPendingBills(shift.id);}catch(e){setPosMsg('ตรวจสอบสถานะบิลก่อนดำเนินการต่อ: '+e.message);}finally{saleLock.current=false;setPosBusy(false);}
 }
 function change(id,delta){if(pending||posBusy)return;setCart(old=>old.map(x=>x.id===id?{...x,qty:x.qty+delta}:x).filter(x=>x.qty>0));}
 return <section className="panel"><h2>POS หน้าร้าน</h2><p><strong>ผู้คิดเงิน: {cashierName}</strong></p><p>ขายหน้าร้านด้วยเงินสด หรือรับเงินสำหรับออเดอร์ออนไลน์เดิม</p>{error?<p role="alert">{error}</p>:!config?<p>กำลังโหลด...</p>:!config.pos_enabled?<p>เปิดระบบ POS ในเมนูตั้งค่าการขายก่อน แล้วกลับมาหน้านี้</p>:<><div style={{display:'grid',gap:12}}><section style={{border:'1px solid #ddd',padding:16,borderRadius:12}}><h3>กะผู้คิดเงิน</h3>{shift?<><p>เปิดกะ {new Date(shift.opened_at).toLocaleString('th-TH')}</p><p>ยอดเงินสด {cashSales.toFixed(2)} บาท · PromptPay {qrSales.toFixed(2)} บาท · {receipts.length} บิล</p><p>เงินสดที่ควรมี {(Number(shift.opening_cash)+cashSales).toFixed(2)} บาท (เฉพาะรายการที่รับผ่าน POS)</p><label>เงินสดนับจริง<input type="number" min="0" step="0.01" value={shiftCash} onChange={e=>setShiftCash(e.target.value)}/></label><button disabled={!!pending||!!serverBills.length||posBusy||shiftCash===''||Number(shiftCash)<0} onClick={()=>{if(window.confirm('ยืนยันปิดกะ?'))posAction('pos_close_shift',{p_shift:shift.id,p_cash:Number(shiftCash)});}}>ปิดกะ</button></>:<><label>เงินสดตั้งต้น<input type="number" min="0" step="0.01" value={shiftCash} onChange={e=>setShiftCash(e.target.value)}/></label><button disabled={!!pending||posBusy||shiftCash===''||Number(shiftCash)<0} onClick={()=>posAction('pos_open_shift',{p_cash:Number(shiftCash)})}>เปิดกะ</button></>}<p role="status">{posMsg}</p>{shift&&<section><h3>บิล QR ค้างชำระ ({serverBills.length})</h3><button disabled={posBusy} onClick={()=>loadPendingBills(shift.id)}>โหลดบิลค้างใหม่</button>{billError&&<p role="alert">{billError}</p>}{serverBills.map(b=><div key={b.order_id}><span>{b.order_number} · {b.total_amount} บาท · {b.payment_status}</span><button disabled={posBusy||!!cart.length||!!(pending&&!pending.recovered)} onClick={()=>recoverBill(b)}>เรียกคืนบิล</button></div>)}</section>}</section>{config.weighted_sales&&<div><h3>หม่าล่า (สูงสุด 10 ถ้วยต่อบิล)</h3><label>ถ้วยที่ <select disabled={!!pending||posBusy} value={bowlNo} onChange={e=>{const n=Number(e.target.value);setBowlNo(n);setSoupId(bowlMeta[n]?.soupId||'');setPosSpice(bowlMeta[n]?.spice||'');}}>{Array.from({length:10},(_,i)=><option key={i+1} value={i+1}>{i+1}</option>)}</select></label><select value={foodId} onChange={e=>{setFoodId(e.target.value);setGrams('');}}><option value="">เลือกวัตถุดิบ</option>{foods.map(f=><option key={f.id} value={f.id}>{f.name} — {f.price_per_100g} บาท/ขีด</option>)}</select><select value={grams} onChange={e=>setGrams(e.target.value)}><option value="">เลือกกรัม</option>{(food?.weight_options||[]).map(g=><option key={g} value={g}>{g} กรัม</option>)}</select><button disabled={!!pending||posBusy||!food||!Number(grams)||weighted.some(x=>(x.bowlNo||1)===bowlNo&&x.ingredientId===foodId)} onClick={()=>{add({id:'weight-'+bowlNo+'-'+food.id,bowlNo,ingredientId:food.id,grams:Number(grams),name:'ถ้วย '+bowlNo+' · '+food.name+' '+grams+' กรัม',cents:Math.round(Number(grams)*Number(food.price_per_100g))});setGrams('');}}>เพิ่มวัตถุดิบ</button><select value={soupId} onChange={e=>{setSoupId(e.target.value);setPosSpice('');patchMeta({soupId:e.target.value,spice:''});}}><option value="">เลือกน้ำซุป / แห้ง</option><option value="dry">แห้ง</option>{posSoups.map(f=><option key={f.id} value={f.id}>{f.name}</option>)}</select>{spiceChoice&&spiceChoice.spice_enabled!==false&&<select value={posSpice} onChange={e=>{setPosSpice(e.target.value);patchMeta({spice:e.target.value});}}><option value="">เลือกระดับเผ็ด</option>{spiceOptions.map(v=><option key={v}>{v}</option>)}</select>}<label>หมายเหตุถ้วย<input maxLength={300} disabled={!!pending||posBusy} value={meta.note||''} onChange={e=>patchMeta({note:e.target.value})}/></label>{sauceCfg?.is_enabled&&weighted.some(x=>(x.bowlNo||1)===bowlNo)&&<fieldset disabled={!!pending||posBusy}><legend>น้ำจิ้มถ้วย {bowlNo}</legend>{cups(bowlNo).map((c,i)=><div key={i}><select value={c.type==='custom'?'custom':String(c.recipe_id)} onChange={e=>patchMeta({sauces:cups(bowlNo).map((v,j)=>j!==i?v:e.target.value==='custom'?{type:'custom',ingredients:[]}:{type:'recipe',recipe_id:Number(e.target.value)})})}><option value="custom">ปรุงเอง</option>{recipes.map(r=><option key={r.id} value={r.id}>{r.name}</option>)}</select>{c.type==='custom'&&parts.map(r=><label key={r.id}>{r.name}<input type="number" min="0" max={r.max_spoons} step="1" value={c.ingredients.find(p=>String(p.ingredient_id)===String(r.id))?.spoons||0} onChange={e=>{const v=Number(e.target.value);if(!Number.isInteger(v)||v<0||v>Number(r.max_spoons))return;patchMeta({sauces:cups(bowlNo).map((x,j)=>j!==i?x:{...x,ingredients:[...x.ingredients.filter(p=>String(p.ingredient_id)!==String(r.id)),...(v?[{ingredient_id:r.id,spoons:v}]:[])]})});}}/></label>)}<button type="button" onClick={()=>patchMeta({sauces:cups(bowlNo).filter((_,j)=>j!==i)})}>ลบน้ำจิ้ม</button></div>)}<button type="button" disabled={allCups.length>=Number(sauceCfg.max_cups)} onClick={()=>patchMeta({sauces:[...cups(bowlNo),recipes.length?{type:'recipe',recipe_id:recipes[0].id}:{type:'custom',ingredients:[]}]})}>เพิ่มน้ำจิ้ม</button></fieldset>}</div>}{config.product_sales&&(config.product_only||config.mixed_sales)&&<div><h3>สินค้าทั่วไป</h3>{items.map(x=><button type="button" key={x.id} onClick={()=>add({id:x.id,name:x.name+' / '+x.unit_name,cents:Math.round(Number(x.price)*100)})}>{x.name} {Number(x.price).toFixed(2)} บาท</button>)}</div>}{config.customer_display?<button type="button" className="primary" onClick={openDisplay}>เปิดจอแสดงผลลูกค้า</button>:<p>เปิดหน้าจอแสดงผลลูกค้าในเมนูตั้งค่าการขายก่อน</p>}{displayOpen&&<div style={{padding:12,border:'1px solid #ddd',borderRadius:8}}><strong>เชื่อมจอลูกค้าอีกเครื่อง</strong><p>เปิดลิงก์นี้บนแท็บเล็ตลูกค้าเท่านั้น ไม่เผยแพร่สู่สาธารณะ</p><input readOnly value={displayLink()} style={{width:'100%'}}/><button type="button" onClick={()=>navigator.clipboard.writeText(displayLink()).catch(()=>setRemoteError('คัดลอกไม่สำเร็จ ให้คัดลอกจากช่องลิงก์'))}>คัดลอกลิงก์</button><button type="button" onClick={()=>setDisplayOpen(false)}>หยุดส่งข้อมูล</button>{remoteError&&<p role="alert">{remoteError}</p>}</div>}<PosReceiptHistory db={db}/><h3>เรียกออเดอร์ออนไลน์</h3>{onlineError&&<p role="alert">{onlineError}</p>}<select value={selectedId} onChange={e=>{setSelectedId(e.target.value);setQrImage('');setReceived('');}}><option value="">กลับไปแสดงตะกร้า</option>{online.filter(o=>eligible(o)&&o.payment_status!=='paid'||o.id===selectedId).map(o=><option key={o.id} value={o.id}>{o.order_number} — {Number(o.total_amount).toFixed(2)} บาท</option>)}</select>{selectedId&&<div><p>{activeOrder?activeOrder.order_number+' · '+activeOrder.payment_status:'ออเดอร์ไม่พร้อมแสดง'}</p>{qrKey&&(qrImage?<img src={qrImage} alt="QR PromptPay" width="220"/>:<p>ยังสร้าง QR ไม่ได้ ตรวจสอบบัญชีพร้อมเพย์ของออเดอร์</p>)}{activeOrder&&shift&&activeOrder.order_status==='pending'&&((activeOrder.payment_method==='cash'&&activeOrder.payment_status==='pending')||(activeOrder.payment_method==='promptpay'&&((activeOrder.payment_status==='reviewing'&&activeOrder.slip_url)||(activeOrder.payment_status==='pending'&&['optional','none'].includes(activeOrder.slip_mode_snapshot)))))&&<div>{activeOrder.payment_method==='cash'?<><label>เงินสดรับจริง<input type="number" min="0" step="0.01" value={received} onChange={e=>setReceived(e.target.value)}/></label><p>เงินทอน {Math.max(0,Number(received)-Number(activeOrder.total_amount)).toFixed(2)} บาท</p></>:<p>ตรวจสอบยอดเข้าบัญชีจริง และสลิปถ้ามี ก่อนยืนยัน</p>}<button className="primary" disabled={!!pending||posBusy||(activeOrder.payment_method==='cash'&&(received===''||Number(received)<Number(activeOrder.total_amount)))} onClick={()=>{if(window.confirm('ยืนยันว่าได้รับเงินจริงสำหรับ '+activeOrder.order_number+' แล้ว?'))posAction('pos_collect_order',{p_order:activeOrder.id,p_shift:shift.id,p_received:activeOrder.payment_method==='cash'?Number(received):null});}}>ยืนยันรับเงินจริง</button></div>}{!shift&&<p>เปิดกะก่อนรับเงิน</p>}<p>PromptPay ใช้เงื่อนไขสลิปของออเดอร์ ระบบไม่ตรวจยอดธนาคารอัตโนมัติ</p></div>}<h3>ตะกร้า</h3><p>รูปแบบที่เปิด: {config.weighted_sales?'ชั่งน้ำหนัก · ':''}{config.product_sales&&config.product_only?'สินค้าอย่างเดียว · ':''}{config.product_sales&&config.weighted_sales&&config.mixed_sales?'ขายผสม':''}</p>{cart.map(x=><div key={x.id} style={{display:'flex',flexWrap:'wrap',gap:8,alignItems:'center'}}><span>{x.name} × {x.qty} = {money(x.cents*x.qty)} บาท</span><button type="button" onClick={()=>change(x.id,-1)}>−</button>{cartKind(x)==='product'&&<button type="button" onClick={()=>change(x.id,1)}>+</button>}</div>)}<p>น้ำจิ้ม {money(sauceCents)} บาท</p>{!validBowls&&<p>ตรวจสอบน้ำซุป ความเผ็ด และน้ำจิ้มทุกถ้วย</p>}<h2>รวม {money(saleTotal)} บาท</h2><label>เงินสดที่รับ<input type="number" min="0" step="0.01" value={cash} onChange={e=>setCash(e.target.value)}/></label><p>{cash!==''&&Number.isFinite(paid)&&paid>=0?(paid>=saleTotal?'เงินทอน '+money(paid-saleTotal):'ขาดอีก '+money(saleTotal-paid)):'กรอกเงินสดเพื่อคำนวณ'} บาท</p>{pending?<div><p>มีบิลที่ยังไม่ยืนยันผล ห้ามรับเงินซ้ำ</p><button disabled={posBusy||!!pending?.recovered} onClick={()=>submitSale()}>ตรวจสอบ / ส่งบิลเดิมอีกครั้ง</button></div>:<button className="primary" disabled={posBusy||!shift||!!selectedId||!cart.length||!validWeights||!allowedCart(cart)||cash===''||!Number.isFinite(paid)||paid<saleTotal||!validBowls} onClick={()=>submitSale()}>บันทึกขายเงินสดจริง</button>}{!pending&&<button className="primary" disabled={posBusy||!shift||!!selectedId||!cart.length||!validWeights||!allowedCart(cart)||!validBowls||saleTotal<=0} onClick={()=>submitSale('promptpay')}>สร้าง QR PromptPay</button>}{qrSale&&<section><h3>บิล {qrSale.order_number} · {qrSale.total_amount} บาท</h3>{qrSale.payment_status==='paid'?<p>รับเงินแล้ว</p>:<>{newQr?<img src={newQr} width="240" alt="QR PromptPay"/>:<p>ไม่สามารถสร้าง QR ได้</p>}<p>{qrSale.payment_status==='reviewing'?'แนบสลิปแล้ว — ตรวจสอบเงินเข้าจริง':qrSale.slip_mode==='required'?'ต้องแนบสลิปก่อนยืนยัน':'ตรวจสอบเงินเข้าจริงก่อนยืนยัน'}</p>{qrSale.slip_mode!=='none'&&['pending','reviewing','rejected'].includes(qrSale.payment_status)&&<label>{qrSale.payment_status==='pending'?'แนบสลิป':'เปลี่ยนสลิป'} {qrSale.slip_mode==='required'?'(บังคับ)':'(ไม่บังคับ)'}<input type="file" accept="image/jpeg,image/png,image/webp" disabled={posBusy} onChange={e=>{const file=e.target.files?.[0];e.target.value='';attachPosSlip(file);}}/></label>}<button disabled={posBusy||!pending||(qrSale.slip_mode==='required'&&qrSale.payment_status!=='reviewing')} onClick={confirmQr}>ยืนยันรับเงินเข้าจริง</button><button type="button" disabled={posBusy||!pending||qrSale.payment_status!=='pending'} onClick={cancelQr}>ยกเลิกบิลและคืนสต็อก</button></>}</section>}{saleResult&&<p role="status">ขายสำเร็จ {saleResult.order_number} ยอด {saleResult.total_amount} บาท</p>}{!validWeights&&<p>บิลพักแบบน้ำหนักรวมเดิมต้องล้างและเลือกวัตถุดิบใหม่</p>}<label>ชื่อบิลพัก (ไม่บังคับ)<input value={billName} maxLength={80} onChange={e=>setBillName(e.target.value)} placeholder="เช่น ลูกค้า 1"/></label>{storageError&&<p role="alert">{storageError}</p>}<button type="button" disabled={!!pending||posBusy||!cart.length||held.length>=100} onClick={()=>{if(saveHeld([...held,{id:crypto.randomUUID(),cart,bowlMeta,sauceCents,cashierName,name:billName.trim()||'บิลพัก',createdAt:new Date().toISOString()}])){setCart([]);setBowlMeta({});setBowlNo(1);setSoupId('');setPosSpice('');setCash('');setBillName('');}}}>พักบิล</button><h3>บิลพัก ({held.length})</h3>{held.map((h,i)=><div key={h.id} style={{border:'1px solid #ddd',padding:12,borderRadius:8}}><strong>{h.name||'บิลพัก'} {i+1}</strong><p>ผู้พักบิล: {h.cashierName||'ไม่ได้บันทึกชื่อ'}</p><p>{h.createdAt?new Date(h.createdAt).toLocaleString('th-TH'):''} · {money(h.cart.reduce((a,x)=>a+x.cents*x.qty,0)+(h.sauceCents||0))} บาท</p><button type="button" disabled={!!pending||posBusy||cart.length>0} onClick={()=>{if(!allowedCart(h.cart)){setStorageError('บิลพักไม่ตรงกับรูปแบบการขายที่เปิดใช้งาน');return;}if(saveHeld(held.filter(x=>x.id!==h.id))){setCart(h.cart);setBowlMeta(h.bowlMeta||{});setBowlNo(1);setSoupId(h.bowlMeta?.[1]?.soupId||'');setPosSpice(h.bowlMeta?.[1]?.spice||'');setCash('');setBillName(h.name||'');}}}>เรียกกลับ</button><button type="button" onClick={()=>{if(window.confirm('ลบบิลพักนี้?'))saveHeld(held.filter(x=>x.id!==h.id));}}>ลบบิลพัก</button></div>)}<button type="button" disabled={!!pending||posBusy} onClick={()=>{setCart([]);setBowlMeta({});setBowlNo(1);setSoupId('');setPosSpice('');setCash('');}}>ล้างตะกร้า</button><p>บิลพักเก็บในเบราว์เซอร์เครื่องนี้แยกตามบัญชี ไม่ซิงค์ข้ามเครื่อง ตะกร้าที่ไม่ได้พักจะหายเมื่อรีเฟรช</p></div></>}</section>;
}

const signageDefaults={layout:'split',name:'MALA TANG',welcome:'ยินดีต้อนรับ',thanks:'ขอบคุณที่ใช้บริการ',color:'#a71920',logo:'',ticker:'',seconds:10,auto:true,details:true,cashier:true,ratio:'auto',fit:'contain',imageScale:100,adQrSize:20,adQrPosition:'bottom-right',payQrSize:340,logoSize:64,fontScale:100,totalSize:90,logoPosition:'left',textPosition:'center',adQrLabel:'สแกนเพื่อดูเพิ่มเติม',ads:[]};
function safeMedia(v){try{const u=new URL(v);return u.protocol==='https:'?u.href:'';}catch{return '';}}
function SignageSettings(){
 const [cfg,setCfg]=useState(signageDefaults),[msg,setMsg]=useState(''),[ready,setReady]=useState(false),[busy,setBusy]=useState(false);
 const patch=(k,v)=>setCfg(c=>({...c,[k]:v}));
 useEffect(()=>{db.from('customer_signage').select('settings').eq('id',1).single().then(({data,error})=>{if(error)setMsg(error.message);else{setCfg({...signageDefaults,...data.settings});setReady(true);}});},[]);
 function edit(i,k,v){setCfg(c=>({...c,ads:c.ads.map((a,j)=>j===i?{...a,[k]:v}:a)}));}
 async function upload(i,file){if(!file)return;setBusy(true);try{const ext={'image/jpeg':'jpg','image/png':'png','image/webp':'webp','image/gif':'gif','video/mp4':'mp4'}[file.type];if(!ext||file.size>10485760)throw Error('ไฟล์ไม่รองรับหรือเกิน 10 MB');const path=crypto.randomUUID()+'.'+ext;const {error}=await db.storage.from('customer-signage').upload(path,file);if(error)throw error;const url=db.storage.from('customer-signage').getPublicUrl(path).data.publicUrl;setCfg(c=>({...c,ads:c.ads.map((a,j)=>j===i?{...a,url,type:ext==='mp4'?'video':'image'}:a)}));}catch(e){setMsg(e.message);}finally{setBusy(false);}}
 async function save(){setBusy(true);try{const {error}=await db.from('customer_signage').update({settings:cfg}).eq('id',1);if(error)throw error;setMsg('บันทึกแล้ว');}catch(e){setMsg(e.message);}finally{setBusy(false);}}
 const field=(k,l,type='text')=><label key={k} style={{display:'grid',gap:6}}>{l}<input type={type} value={cfg[k]} onChange={e=>patch(k,e.target.value)}/></label>;
 const choice=(k,l,opts)=><label style={{display:'grid',gap:6}}>{l}<select value={cfg[k]} onChange={e=>patch(k,e.target.value)}>{opts.map(([v,t])=><option key={v} value={v}>{t}</option>)}</select></label>;
 const range=(k,l,min,max)=><label style={{display:'grid',gap:6}}>{l}: {cfg[k]}<input type="range" min={min} max={max} value={cfg[k]} onChange={e=>patch(k,Number(e.target.value))}/></label>;
 const grid={display:'grid',gridTemplateColumns:'repeat(auto-fit,minmax(min(100%,220px),1fr))',gap:16};
 const panel={border:'1px solid #ddd',borderRadius:12,padding:16,marginBottom:16};
 const positions=[['bottom-right','ขวาล่าง'],['bottom-left','ซ้ายล่าง'],['top-right','ขวาบน'],['top-left','ซ้ายบน'],['center','กลางล่าง']];
 function move(i,d){setCfg(c=>{const ads=[...c.ads];if(i+d<0||i+d>=ads.length)return c;[ads[i],ads[i+d]]=[ads[i+d],ads[i]];return {...c,ads};});}
 return <fieldset disabled={!ready||busy} style={{border:0,padding:0,minWidth:0}}><h2>ตั้งค่าหน้าจอลูกค้า</h2><section style={panel}><h3>รูปแบบและขนาด</h3><div style={grid}>{choice('layout','รูปแบบ',[['split','แดงดำ แบ่งสองฝั่ง'],['light','พื้นขาว'],['focus','เน้น QR']])}{choice('ratio','สัดส่วนจอ',[['auto','อัตโนมัติ'],['16/9','16:9'],['9/16','9:16'],['4/3','4:3']])}{choice('fit','การจัดภาพ',[['contain','เห็นภาพครบ'],['cover','เต็มพื้นที่']])}{range('imageScale','ขนาดภาพ (%)',50,150)}{range('adQrSize','ขนาด QR โฆษณา (%)',10,35)}{choice('adQrPosition','ตำแหน่ง QR โฆษณา',positions)}{range('payQrSize','ขนาด QR ชำระเงิน (px)',160,600)}{range('logoSize','ขนาดโลโก้ (px)',24,180)}{range('fontScale','ขนาดตัวหนังสือ (%)',75,150)}{range('totalSize','ขนาดยอดเงิน (px)',40,120)}{choice('logoPosition','ตำแหน่งโลโก้',[['left','ซ้าย'],['center','กลาง'],['right','ขวา']])}{choice('textPosition','ตำแหน่งข้อความ',[['left','ซ้าย'],['center','กลาง'],['right','ขวา']])}</div></section><section style={panel}><h3>ข้อความและโลโก้</h3><div style={grid}>{[['name','ชื่อร้าน'],['welcome','ข้อความต้อนรับ'],['thanks','ข้อความขอบคุณ'],['logo','HTTPS URL โลโก้'],['ticker','ข้อความประกาศ'],['adQrLabel','ข้อความกำกับ QR โฆษณา']].map(([k,l])=>field(k,l))}{field('color','สีหลัก','color')}{range('seconds','วินาทีหลังชำระเงิน',5,60)}</div>{[['auto','กลับหน้าต้อนรับอัตโนมัติ'],['details','แสดงรายละเอียดรายชาม'],['cashier','แสดงชื่อผู้คิดเงิน']].map(([k,l])=><label key={k} style={{display:'block',marginTop:10}}><input type="checkbox" checked={cfg[k]} onChange={e=>patch(k,e.target.checked)}/>{l}</label>)}</section><h3>จัดการโฆษณา</h3>{cfg.ads.map((a,i)=><section key={i} style={panel}><h4>โฆษณา {i+1}</h4>{safeMedia(a.url)&&(a.type==='video'?<video src={safeMedia(a.url)} controls style={{width:'100%',maxHeight:180}}/>:<img src={safeMedia(a.url)} alt="ตัวอย่าง" style={{width:'100%',maxHeight:180,objectFit:'contain'}}/>)}<div style={grid}>{[['name','ชื่อโฆษณา'],['url','HTTPS URL สื่อ'],['link','HTTPS ลิงก์ปลายทาง']].map(([k,l])=><label key={k} style={{display:'grid',gap:6}}>{l}<input value={a[k]||''} onChange={e=>edit(i,k,e.target.value)}/></label>)}<label>ประเภท<select value={a.type} onChange={e=>edit(i,'type',e.target.value)}><option value="image">ภาพ / GIF</option><option value="video">MP4</option></select></label><label>อัปโหลดสื่อ<input type="file" accept="image/jpeg,image/png,image/webp,image/gif,video/mp4" onChange={e=>upload(i,e.target.files[0])}/></label><label>วินาที<input type="number" min="3" max="60" value={a.duration} onChange={e=>edit(i,'duration',Number(e.target.value))}/></label>{[['start','เริ่ม (เวลาไทย)'],['end','สิ้นสุด (เวลาไทย)']].map(([k,l])=><label key={k}>{l}<input type="datetime-local" value={a[k]||''} onChange={e=>edit(i,k,e.target.value)}/></label>)}<label>ขนาดภาพเฉพาะรายการ (%)<input type="number" min="50" max="150" value={a.scale??cfg.imageScale} onChange={e=>edit(i,'scale',Math.max(50,Math.min(150,Number(e.target.value))))}/></label></div><div style={{display:'flex',flexWrap:'wrap',gap:12,marginTop:12}}><label><input type="checkbox" checked={a.active} onChange={e=>edit(i,'active',e.target.checked)}/>เปิดใช้งาน</label><label><input type="checkbox" checked={a.qr} onChange={e=>edit(i,'qr',e.target.checked)}/>QR ลิงก์</label><button type="button" disabled={!i} onClick={()=>move(i,-1)}>เลื่อนขึ้น</button><button type="button" disabled={i===cfg.ads.length-1} onClick={()=>move(i,1)}>เลื่อนลง</button><button type="button" onClick={()=>patch('ads',cfg.ads.filter((_,j)=>j!==i))}>ลบรายการ</button></div></section>)}<button type="button" onClick={()=>patch('ads',[...cfg.ads,{name:'',type:'image',url:'',link:'',duration:10,active:true,qr:true}])}>เพิ่มโฆษณา</button> <button type="button" className="primary" onClick={save}>บันทึกหน้าจอลูกค้า</button><p role="status">{msg}</p></fieldset>;
}
function PosCustomerDisplay(){
 const id=new URLSearchParams(window.location.search).get('pos-display');
 const [bill,setBill]=useState(null),[last,setLast]=useState(0),[now,setNow]=useState(Date.now()),[cfg,setCfg]=useState(signageDefaults),[idx,setIdx]=useState(0),[adQr,setAdQr]=useState(''),[paidAt,setPaidAt]=useState(0);
 useEffect(()=>{if(!/^[0-9a-f-]{36}$/i.test(id||'')||!window.BroadcastChannel)return;const channel=new BroadcastChannel('mala-pos-'+id);channel.onmessage=e=>{const v=e.data;if(v&&Array.isArray(v.items)&&Number.isFinite(v.total)){setBill(v);setLast(Date.now());}};channel.postMessage({ready:true});const t=setInterval(()=>setNow(Date.now()),500);return()=>{clearInterval(t);channel.close();};},[id]);
 useEffect(()=>{if(!db||!/^[0-9a-f-]{36}$/i.test(id||''))return;let alive=true,busy=false;async function poll(){if(busy)return;busy=true;try{const {data,error}=await db.rpc('read_pos_display',{p_id:id});if(alive&&!error&&data&&Array.isArray(data.items)&&Number.isFinite(data.total)){setBill(data);setLast(Date.now());}}catch{}finally{busy=false;}}poll();const t=setInterval(poll,2000);const clock=setInterval(()=>setNow(Date.now()),500);return()=>{alive=false;clearInterval(t);clearInterval(clock);};},[id]);
 useEffect(()=>{let alive=true;async function load(){if(!db)return;const {data}=await db.from('customer_signage').select('settings').eq('id',1).single();if(alive&&data)setCfg({...signageDefaults,...data.settings});}load();const t=setInterval(load,15000);return()=>{alive=false;clearInterval(t);};},[]);
 useEffect(()=>{setPaidAt(bill?.status==='paid'?Date.now():0);},[bill?.orderNumber,bill?.status]);
 const ads=(cfg.ads||[]).filter(a=>a.active&&safeMedia(a.url)&&(!a.start||now>=Date.parse(a.start+'+07:00'))&&(!a.end||now<Date.parse(a.end+'+07:00')));const ad=ads[idx%Math.max(1,ads.length)];
 useEffect(()=>{const t=setTimeout(()=>setIdx(i=>i+1),Math.max(3,Math.min(60,Number(ad?.duration)||10))*1000);return()=>clearTimeout(t);},[idx,ad?.url,ad?.duration]);
 useEffect(()=>{let alive=true;setAdQr('');if(ad?.qr&&safeMedia(ad.link))QRCode.toDataURL(safeMedia(ad.link),{width:180,margin:4}).then(v=>{if(alive)setAdQr(v);}).catch(()=>{});return()=>{alive=false;};},[ad?.link,ad?.qr]);
 const live=bill&&now-last<5000,success=live&&bill.online&&bill.status==='paid',idle=!live||(!bill.orderNumber&&!bill.items.length)||(success&&cfg.auto&&paidAt&&now-paidAt>=cfg.seconds*1000),fmt=n=>(Number(n)/100).toLocaleString('th-TH',{minimumFractionDigits:2,maximumFractionDigits:2}),light=cfg.layout==='light',color=/^#[0-9a-f]{6}$/i.test(cfg.color)?cfg.color:'#a71920';
 return <main style={{minHeight:'100vh',fontSize:cfg.fontScale+'%',maxWidth:cfg.ratio==='auto'?'100%':`min(100%, calc(100vh * ${cfg.ratio}))`,margin:'auto',background:light?'#fff':'#171717',color:light?'#222':'#fff',padding:'clamp(16px,3vw,40px)',boxSizing:'border-box'}}><header style={{display:'flex',alignItems:'center',gap:16,justifyContent:cfg.logoPosition==='center'?'center':cfg.logoPosition==='right'?'flex-end':'flex-start',flexDirection:cfg.logoPosition==='right'?'row-reverse':'row',background:color,color:'#fff',padding:16,borderRadius:12}}>{safeMedia(cfg.logo)&&<img src={safeMedia(cfg.logo)} alt="โลโก้" width={cfg.logoSize}/>}<h1>{cfg.name}</h1><button type="button" onClick={()=>document.fullscreenElement?document.exitFullscreen?.():document.documentElement.requestFullscreen?.().catch(()=>{})}>เต็มจอ</button></header>{idle?<section style={{textAlign:cfg.textPosition}}><h1>{cfg.welcome}</h1>{ad&&<div style={{position:'relative',overflow:'hidden',height:'65vh',display:'grid',placeItems:'center'}}><a style={{width:'100%',height:'100%',display:'grid',placeItems:'center'}} href={safeMedia(ad.link)||undefined} target="_blank" rel="noopener noreferrer">{ad.type==='video'?<video key={ad.url} src={safeMedia(ad.url)} autoPlay muted loop playsInline style={{width:'100%',height:'65vh',objectFit:cfg.fit,transform:`scale(${(ad.scale??cfg.imageScale)/100})`}}/>:<img src={safeMedia(ad.url)} alt={ad.name} style={{width:'100%',height:'65vh',objectFit:cfg.fit,transform:`scale(${(ad.scale??cfg.imageScale)/100})`}}/>}</a>{adQr&&<div style={{position:'absolute',top:cfg.adQrPosition.startsWith('top')?8:undefined,bottom:cfg.adQrPosition.startsWith('top')?undefined:8,left:cfg.adQrPosition.endsWith('left')?8:cfg.adQrPosition==='center'?'50%':undefined,right:cfg.adQrPosition.endsWith('right')?8:undefined,transform:cfg.adQrPosition==='center'?'translateX(-50%)':undefined,width:cfg.adQrSize+'%',maxWidth:'40vh',background:'white',color:'#222',padding:6,textAlign:'center'}}><img src={adQr} alt="QR ลิงก์โฆษณา" style={{width:'100%'}}/><small>{cfg.adQrLabel}</small></div>}</div>}{!live&&<p>รอเชื่อมต่อเคาน์เตอร์</p>}<p>{cfg.ticker}</p></section>:<><p>{bill.orderNumber||'ตะกร้าทดลอง'} {cfg.cashier&&bill.cashierName?' · ผู้คิดเงิน: '+bill.cashierName:''}</p><div style={{display:'grid',gridTemplateColumns:cfg.layout==='focus'?'1fr':'repeat(auto-fit,minmax(min(100%,320px),1fr))',gap:24}}><section style={{maxHeight:'70vh',overflow:'auto'}}>{cfg.details&&bill.bowls?.length?bill.bowls.map(b=><article key={b.id} style={{padding:12,borderBottom:'1px solid #888'}}><h2>ชามที่ {b.bowl_number}</h2><p>{b.cooking_method==='dry'?'แบบแห้ง':b.soup_name} · {b.spice_level}</p>{(bill.details||[]).filter(x=>x.bowl_id===b.id).map((x,i)=><p key={i}>{x.ingredient_name} {x.weight_grams} กรัม — {Number(x.price).toFixed(2)} บาท</p>)}{(bill.sauces||[]).filter(x=>x.bowl_id===b.id).map((x,i)=><p key={i}>น้ำจิ้ม: {x.sauce_name||'ปรุงเอง'} · {Number(x.price).toFixed(2)} บาท</p>)}<p>{b.bowl_note}</p><strong>{b.total_weight} กรัม · {Number(b.total_amount).toFixed(2)} บาท</strong></article>):bill.items.map((x,i)=><p key={i}>{x.name} × {x.qty} — {fmt(x.amount)} บาท</p>)}{(bill.products||[]).map((x,i)=><p key={i}>{x.product_name} × {x.quantity} — {(Number(x.unit_price)*x.quantity).toFixed(2)} บาท</p>)}</section><section style={{textAlign:'center',padding:24,borderRadius:16,background:success?'#14532d':color,color:'white'}}><h2>{success?'ชำระเงินสำเร็จ':'ยอดชำระ'}</h2><strong style={{fontSize:`clamp(32px,7vw,${cfg.totalSize}px)`}}>{fmt(bill.total)} บาท</strong>{success?<h2>{cfg.thanks}</h2>:<>{bill.status==='pending'&&bill.qr&&<div><img src={bill.qr} alt="QR PromptPay" style={{width:`min(${cfg.payQrSize}px,100%)`,background:'white'}}/><p>สแกนชำระเงิน</p></div>}<p>{bill.status==='reviewing'?'รอตรวจสอบสลิป':bill.online?'รอชำระเงิน':'ทดลอง ไม่รับเงินจริง'}</p>{bill.paid!=null&&<p>รับ {fmt(bill.paid)} บาท · {bill.paid>=bill.total?'ทอน':'ขาด'} {fmt(Math.abs(bill.paid-bill.total))} บาท</p>}</>}</section></div></>}</main>;
}

function PaymentConfigurationPanel(){
 const [config,setConfig]=useState(null),[message,setMessage]=useState(''),[busy,setBusy]=useState(false);
 useEffect(()=>{let alive=true;db.from('payment_configuration').select('*').eq('id',1).single().then(({data,error})=>{if(alive){if(error)setMessage('โหลดการตั้งค่าไม่สำเร็จ: '+error.message);else setConfig(data);}});return()=>{alive=false;};},[]);
 const change=(key,value)=>setConfig(old=>({...old,[key]:value}));
 async function save(e){e.preventDefault();setBusy(true);setMessage('');try{const {id,...values}=config;const {data,error}=await db.from('payment_configuration').update(values).eq('id',1).select('id').single();if(error||!data)throw error||new Error('ไม่พบข้อมูล');setMessage('บันทึกการตั้งค่าร่างสำเร็จ');}catch(error){setMessage('บันทึกไม่สำเร็จ: '+error.message);}finally{setBusy(false);}}
 return <section className="panel"><h2>ตั้งค่าการชำระเงิน</h2><p>เปิด–ปิดเงินสดและ QR สำหรับออเดอร์ใหม่ได้แล้ว เงื่อนไขสลิปใช้กับออเดอร์ใหม่ ส่วนธนาคาร เบอร์พร้อมเพย์ และเสียงยังเป็นการตั้งค่าร่าง ออเดอร์เดิมไม่เปลี่ยนแปลง</p>{config&&<form onSubmit={save}><label>ธนาคาร<input maxLength={100} value={config.bank_name} onChange={e=>change('bank_name',e.target.value)}/></label><label>หมายเลขพร้อมเพย์<input inputMode="numeric" pattern="[0-9]{10}|[0-9]{13}" maxLength={13} value={config.promptpay_target} onChange={e=>change('promptpay_target',e.target.value)}/></label><label>การแนบสลิป<select value={config.slip_mode} onChange={e=>change('slip_mode',e.target.value)}><option value="required">บังคับแนบสลิป</option><option value="optional">แนบหรือไม่ก็ได้</option><option value="none">ไม่ต้องแนบ</option></select></label>{[['cash_enabled','รับเงินสด'],['qr_enabled','รับเงินผ่าน QR'],['sound_enabled','เสียงแจ้งเตือน']].map(([key,label])=><label key={key}><input type="checkbox" checked={config[key]} onChange={e=>change(key,e.target.checked)}/>{label}</label>)}<p>ตรวจสอบเงินเข้าอัตโนมัติ: ยังไม่ได้เชื่อมผู้ให้บริการ</p><button disabled={busy} type="submit">{busy?'กำลังบันทึก':'บันทึกการตั้งค่าร่าง'}</button></form>}<p role="status">{message}</p></section>;
}
