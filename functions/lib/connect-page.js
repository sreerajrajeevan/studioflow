'use strict';

// Values are validated digits or server constants. Nothing typed by a person is
// placed in this page; the studio name is set through textContent.
function connectPage({appId,configId,apiVersion,nonce}) {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Connect WhatsApp</title>
<style nonce="${nonce}">
:root{color-scheme:light dark}
body{font:17px/1.5 system-ui,sans-serif;margin:0;min-height:100vh;display:grid;place-items:center;background:Canvas;color:CanvasText}
main{max-width:26rem;padding:24px}
h1{font-size:1.5rem;line-height:1.25;margin:0 0 12px}
button{font:inherit;font-weight:600;width:100%;min-height:52px;border:0;border-radius:12px;background:#146c43;color:#fff}
button:disabled{opacity:.55}
#status{min-height:3em}
</style></head><body><main>
<h1 id="title">Connect WhatsApp</h1>
<p id="intro">Facebook will open and ask you to choose your WhatsApp Business number and approve StudioFlow. Your password stays with Facebook.</p>
<button id="go" type="button" disabled>Continue with Facebook</button>
<p id="status" role="status">Loading…</p>
</main>
<script nonce="${nonce}">
(function(){
  var ticket=location.hash.slice(1),go=document.getElementById('go'),status=document.getElementById('status');
  var chosen=null,code=null,sending=false,sdk=false,allowed=false;
  history.replaceState(null,'',location.pathname);
  function say(text){status.textContent=text;}
  function ready(){if(sdk&&allowed){go.disabled=false;say('');}}
  function post(body){
    body.ticket=ticket;
    return fetch(location.pathname,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})
      .then(function(r){return r.json().then(function(d){if(!r.ok)throw new Error(d.error);return d;});});
  }
  function finish(){
    if(!chosen||!code||sending)return;
    sending=true;say('Connecting your number…');
    post({code:code,businessAccountId:chosen.waba_id,phoneNumberId:chosen.phone_number_id||''}).then(function(d){
      document.getElementById('title').textContent='WhatsApp connected';
      document.getElementById('intro').textContent='+'+d.phone+' is connected. Go back to StudioFlow to switch on messages.';
      go.hidden=true;say('');
    }).catch(function(e){say(e.message||'Could not connect. Please try again.');go.disabled=false;})
      .then(function(){sending=false;code=null;chosen=null;});
  }
  window.addEventListener('message',function(event){
    var host;try{host=new URL(event.origin);}catch(e){return;}
    if(host.protocol!=='https:'||(host.hostname!=='facebook.com'&&!host.hostname.endsWith('.facebook.com')))return;
    var data;try{data=JSON.parse(event.data);}catch(e){return;}
    if(!data||data.type!=='WA_EMBEDDED_SIGNUP')return;
    if(String(data.event).indexOf('FINISH')===0&&data.data&&data.data.waba_id){chosen=data.data;finish();}
    else if(data.event==='CANCEL'||data.event==='ERROR'){say('Setup was not finished. You can try again.');go.disabled=false;}
  });
  window.fbAsyncInit=function(){
    FB.init({appId:'${appId}',autoLogAppEvents:false,xfbml:false,version:'${apiVersion}'});
    sdk=true;ready();
  };
  go.addEventListener('click',function(){
    go.disabled=true;code=null;chosen=null;say('Finish the steps in the Facebook window.');
    FB.login(function(response){
      if(response.authResponse&&response.authResponse.code){code=response.authResponse.code;finish();
        setTimeout(function(){if(code&&!chosen){code=null;say('Meta did not say which number to use. Please try again.');go.disabled=false;}},20000);}
      else{say('Setup was not finished. You can try again.');go.disabled=false;}
    },{config_id:'${configId}',response_type:'code',override_default_response_type:true,
      extras:{setup:{}}});
  });
  post({}).then(function(d){
    document.getElementById('title').textContent='Connect WhatsApp to '+d.studio;allowed=true;ready();
  }).catch(function(e){say(e.message||'Open this page again from StudioFlow.');});
  setTimeout(function(){if(!sdk)say('Facebook did not load. Check your connection or turn off any ad blocker, then open this page again from StudioFlow.');},15000);
})();
</script>
<script nonce="${nonce}" async defer crossorigin="anonymous" src="https://connect.facebook.net/en_US/sdk.js"></script>
</body></html>`;
}

module.exports = {connectPage};
