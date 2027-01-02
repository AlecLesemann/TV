const params = new URLSearchParams(location.search);
const url = params.get("url") || "";
const error = params.get("error") || "";
const host = url ? new URL(url).hostname.replace(/^www\./, "") : "the service";
document.getElementById("text").textContent = navigator.onLine && !/INTERNET_DISCONNECTED/.test(error)
  ? `${host} did not respond. It may be down, or blocked on this network.${error ? ` (${error.replace("net::", "")})` : ""}`
  : "This TV is not connected to the internet. Check the network in Settings, then try again.";

const buttons = [document.getElementById("retry"), document.getElementById("home")];
const retry = () => location.replace(url);
const exit = () => chrome.runtime.sendMessage({ type: "exit" });
buttons[0].onclick = retry;
buttons[1].onclick = exit;
buttons[0].focus();
addEventListener("keydown", (e) => {
  if (e.key === "ArrowLeft") buttons[0].focus();
  else if (e.key === "ArrowRight") buttons[1].focus();
  else if (e.key === "Escape") exit();
});
addEventListener("online", retry);
