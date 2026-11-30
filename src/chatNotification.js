// Some mobile browsers only support notifications from a service worker.
export async function notifyChat(title, body, browser = globalThis) {
  if (browser.Notification?.permission !== 'granted') return;
  try {
    const registration = await browser.navigator?.serviceWorker?.getRegistration();
    if (registration?.showNotification) {
      await registration.showNotification(title, {body});
      return;
    }
    new browser.Notification(title, {body});
  } catch {
    // The caller already displays the message in the order's chat.
  }
}
