import React, {useEffect, useState} from 'react';

export default function ChatImage({db, orderId, messageId, path, trackingToken}) {
  const [url, setUrl] = useState('');
  const [failed, setFailed] = useState(false);
  const [retry, setRetry] = useState(0);
  useEffect(() => {
    let active = true;
    let timer;
    async function load() {
      try {
        const result = trackingToken
          ? await db.functions.invoke('get-chat-image-url', {body: {
              order_id: orderId, message_id: messageId, tracking_token: trackingToken
            }})
          : await db.storage.from('chat-images').createSignedUrl(path, 300);
        const signed = trackingToken ? result.data?.signed_url : result.data?.signedUrl;
        if (result.error || !signed) throw Error();
        if (!active) return;
        setUrl(signed);
        setFailed(false);
        timer = setTimeout(load, 240000);
      } catch {
        if (active) {
          setUrl('');
          setFailed(true);
        }
      }
    }
    setUrl('');
    setFailed(false);
    load();
    return () => {active = false; clearTimeout(timer);};
  }, [db, orderId, messageId, path, trackingToken, retry]);
  if (failed) return <button type="button" onClick={()=>setRetry(n=>n+1)}>โหลดภาพแชทอีกครั้ง</button>;
  if (!url) return <small>กำลังโหลดภาพแชท…</small>;
  return <a href={url} target="_blank" rel="noopener noreferrer"><img className="chat-attachment" src={url} alt="ภาพจากแชท" loading="lazy" onError={()=>setFailed(true)}/></a>;
}
