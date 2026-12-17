// Compact JWE using one ephemeral P-256 key for each recipient, RFC 7518 section 4.6.
const enc = new TextEncoder();
function b64(bytes) {
  return btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"");
}

export async function encrypt(publicKey, recipient, content) {
  const subtle = globalThis.crypto.subtle;
  const raw = Uint8Array.from(atob(publicKey.replaceAll("-","+").replaceAll("_","/")+"="), c=>c.charCodeAt(0));
  const alg = {name:"ECDH", namedCurve:"P-256"};
  const receiver = await subtle.importKey("raw",raw,alg,false,[]);
  const pair = await subtle.generateKey(alg,true,["deriveBits"]);
  const {kty,crv,x,y} = await subtle.exportKey("jwk",pair.publicKey);
  const protectedText = b64(enc.encode(JSON.stringify({
    alg:"ECDH-ES",enc:"A256GCM",typ:"staya-sighting/1",kid:recipient,epk:{kty,crv,x,y}
  })));
  const shared = await subtle.deriveBits({name:"ECDH",public:receiver},pair.privateKey,256);
  const input = Uint8Array.of(0,0,0,1,...new Uint8Array(shared),0,0,0,7,...enc.encode("A256GCM"),
                              0,0,0,0,0,0,0,0,0,0,1,0);
  const cek = await subtle.importKey("raw",await subtle.digest("SHA-256",input),"AES-GCM",false,["encrypt"]);
  const iv = globalThis.crypto.getRandomValues(new Uint8Array(12));
  const sealed = new Uint8Array(await subtle.encrypt({name:"AES-GCM",iv,additionalData:enc.encode(protectedText)},
                                  cek,enc.encode(JSON.stringify(content))));
  return [protectedText,"",b64(iv),b64(sealed.slice(0,-16)),b64(sealed.slice(-16))].join(".");
}

if (typeof document !== "undefined") {
  const form = document.querySelector("#sighting");
  for (const id of ["recipient", "note"]) {
    document.getElementById(id)?.addEventListener("input", () => {
      document.querySelector("#consent").checked=false;
    });
  }
  if (form) form.addEventListener("submit", async e=>{
    e.preventDefault();
    const status = document.querySelector("#sent");
    const choice = document.querySelector("#recipient").selectedOptions[0];
    const text = document.querySelector("#note").value.trim();
    if (!text || !choice?.value || !document.querySelector("#consent").checked) return;
    const send = form.querySelector("button");
    send.disabled=true;
    try {
      const locator=location.pathname;
      const recipient=choice.value;
      const revision=Number(form.dataset.revision);
      const envelope=await encrypt(choice.dataset.key,recipient,
        {type:"staya-sighting/1",locator,recipient,revision,text,sent_at:Math.floor(Date.now()/1000)});
      const result = await fetch("/staya/v1/lab/sighting",{method:"POST",redirect:"error",credentials:"omit",
        headers:{"Content-Type":"application/json","X-Staya-Lab":"regtest"},
        body:JSON.stringify({locator,recipient,revision,envelope})});
      if (!result.ok) throw new Error("Unable to deliver");
      status.textContent="Encrypted note queued for the selected manager.";
      form.reset();
    } catch {
      status.textContent="Delivery unconfirmed. Recheck the current card before sending again.";
      send.disabled=false;
    }
  });
}
