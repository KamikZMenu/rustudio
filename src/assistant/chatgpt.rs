//! Experimental native Sign in with ChatGPT provider. Never uses the BYOK endpoint or key.
use base64::{engine::general_purpose::URL_SAFE_NO_PAD as B64, Engine as _};
use ring::{rand::{SecureRandom, SystemRandom}, signature};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{io::{BufRead, BufReader, Write}, net::TcpListener, path::PathBuf, sync::{Mutex, OnceLock}, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};
use url::Url;
use super::byok::ModelOption;
use rustudio_account::assistant::{ApiMessage, ContentBlock, StreamEvent, StreamMetadata, ToolDefinition};
const ISS: &str = "https://auth.openai.com";
const TOKEN: &str = "https://auth.openai.com/api/accounts/oauth/token";
const RESOURCE: &str = "https://api.openai.com/v1";
const SCOPE: &str = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct";
const PLAN: &str = "chatgpt.tokens.use.direct";
pub const USAGE: &str = "https://chatgpt.com/settings/usage";
#[derive(Clone, Default, Serialize, Deserialize)]
struct Profile { client_id: String, subject: String, email: String, id_token: String, access: String, refresh: String, scope: String, expires: u64 }
impl Profile { fn ready(&self) -> bool { !self.access.is_empty() && self.scope.split_whitespace().any(|s| s == PLAN) && (self.expires > now() || !self.refresh.is_empty()) } }
#[derive(Default, Serialize, Deserialize)]
struct Store { host: String, profiles: Vec<Profile>, active: Option<usize> }
#[derive(Default)]
struct Runtime { store: Store, busy: bool, notice: String, revision: u64 }
static STATE: OnceLock<Mutex<Runtime>> = OnceLock::new();
static REFRESH: Mutex<()> = Mutex::new(());
fn state() -> &'static Mutex<Runtime> { STATE.get_or_init(|| Mutex::new(Runtime { store: load(), ..Default::default() })) }
fn now() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs() }
fn path() -> Result<PathBuf,String> { Ok(dirs::config_dir().ok_or("No local config directory")?.join("rustudio").join("chatgpt-session.json")) }
fn load() -> Store { path().ok().and_then(|p| std::fs::read(p).ok()).and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default() }
fn random() -> Result<String,String> { let mut bytes=[0u8;32]; SystemRandom::new().fill(&mut bytes).map_err(|_| "Secure random generator failed")?; Ok(B64.encode(bytes)) }
fn host_id() -> Result<String,String> { let mut b=[0u8;16]; SystemRandom::new().fill(&mut b).map_err(|_| "Secure random generator failed")?; b[6]=(b[6]&15)|64; b[8]=(b[8]&63)|128; let h:String=b.iter().map(|x|format!("{x:02x}")).collect(); Ok(format!("urn:uuid:{}-{}-{}-{}-{}",&h[..8],&h[8..12],&h[12..16],&h[16..20],&h[20..])) }
fn save(s: &Store) -> Result<(),String> {
    let p=path()?; std::fs::create_dir_all(p.parent().ok_or("Invalid config directory")?).map_err(|_|"Cannot create config directory")?;
    // On Windows do not persist bearer credentials in a plaintext file. Reauthorize on restart.
    #[cfg(windows)] let bytes = { let mut v=serde_json::to_value(s).map_err(|_|"Cannot serialize session")?; if let Some(a)=v["profiles"].as_array_mut(){for p in a{for k in ["id_token","access","refresh","scope"]{p[k]=json!("");} p["expires"]=json!(0);}} serde_json::to_vec(&v).map_err(|_|"Cannot serialize session")? };
    #[cfg(not(windows))] let bytes=serde_json::to_vec(s).map_err(|_|"Cannot serialize session")?;
    let tmp=p.with_extension(format!("{}.tmp",random()?));
    let mut opts=std::fs::OpenOptions::new(); opts.create_new(true).write(true);
    #[cfg(unix)] { use std::os::unix::fs::OpenOptionsExt; opts.mode(0o600); }
    let result=(|| -> std::io::Result<()> { let mut f=opts.open(&tmp)?; f.write_all(&bytes)?; f.sync_all()?; drop(f); std::fs::rename(&tmp,&p)?; Ok(()) })();
    if result.is_err(){let _=std::fs::remove_file(&tmp); return Err("Cannot save protected ChatGPT session".into());} Ok(())
}
fn agent(seconds:u64)->ureq::Agent { ureq::Agent::config_builder().timeout_global(Some(Duration::from_secs(seconds))).http_status_as_error(false).max_redirects(0).build().new_agent() }
fn field<'a>(v:&'a Value,k:&str)->Result<&'a str,String>{v[k].as_str().filter(|s|!s.is_empty()).ok_or_else(||format!("Missing OAuth field: {k}"))}
fn form(pairs:&[(&str,&str)])->String { url::form_urlencoded::Serializer::new(String::new()).extend_pairs(pairs.iter().copied()).finish() }
fn request_token(pairs:&[(&str,&str)])->Result<Value,String>{let r=agent(30).post(TOKEN).header("Content-Type","application/x-www-form-urlencoded").send(form(pairs).as_bytes()).map_err(|_|"OAuth network request failed")?; let status=r.status().as_u16(); if !(200..300).contains(&status){return Err(format!("OAuth HTTP {status}. Reconnect your ChatGPT account."));} serde_json::from_str(&r.into_body().read_to_string().map_err(|_|"Cannot read OAuth reply")?).map_err(|_|"Invalid OAuth reply".into())}
fn verify_identity(token:&str, client:&str, nonce:&str)->Result<Value,String>{
    let p:Vec<_>=token.split('.').collect(); if p.len()!=3{return Err("Invalid ID token".into());}
    let decode=|s:&str|B64.decode(s).map_err(|_|"Invalid ID token encoding".to_string());
    let h:Value=serde_json::from_slice(&decode(p[0])?).map_err(|_|"Invalid ID token header")?;
    if h["alg"]!="RS256" {return Err("Unsupported ID token signature".into());} let kid=field(&h,"kid")?;
    let r=agent(20).get("https://auth.openai.com/.well-known/jwks.json").call().map_err(|_|"Cannot retrieve OpenAI signing keys")?;
    if r.status().as_u16()!=200{return Err("Cannot retrieve OpenAI signing keys".into());}
    let keys:Value=serde_json::from_str(&r.into_body().read_to_string().map_err(|_|"Cannot read signing keys")?).map_err(|_|"Invalid signing keys")?;
    let key=keys["keys"].as_array().and_then(|a|a.iter().find(|k|k["kid"]==kid && k["kty"]=="RSA")).ok_or("Unknown signing key")?;
    let n=decode(field(key,"n")?)?;let e=decode(field(key,"e")?)?;
    signature::RsaPublicKeyComponents{n:&n,e:&e}.verify(&signature::RSA_PKCS1_2048_8192_SHA256,format!("{}.{}",p[0],p[1]).as_bytes(),&decode(p[2])?).map_err(|_|"ID token signature verification failed")?;
    let v:Value=serde_json::from_slice(&decode(p[1])?).map_err(|_|"Invalid ID token claims")?;
    let aud=&v["aud"]; let audience=aud.as_str()==Some(client)||aud.as_array().is_some_and(|a|a.iter().any(|x|x.as_str()==Some(client)) && (a.len()==1||v["azp"].as_str()==Some(client)));
    if v["iss"]!=ISS||!audience||v["nonce"]!=nonce||v["exp"].as_u64().unwrap_or(0)<=now()||v["iat"].as_u64().is_none_or(|t|t>now()+60)||v["nbf"].as_u64().is_some_and(|t|t>now()+60){return Err("ID token claims did not validate".into());} field(&v,"sub")?; Ok(v)
}
fn apply_tokens(p:&mut Profile,v:&Value,initial:bool)->Result<(),String>{
    if !field(v,"token_type")?.eq_ignore_ascii_case("bearer"){return Err("Unexpected OAuth token type".into());}
    let scope=v["scope"].as_str().unwrap_or(if initial{""}else{&p.scope}).to_string();
    if !scope.split_whitespace().any(|x|x==PLAN)||!scope.split_whitespace().any(|x|x=="resource.invoke"){return Err("ChatGPT plan usage permission was not granted".into());}
    let access=field(v,"access_token")?.to_string(); let refresh=v["refresh_token"].as_str().filter(|s|!s.is_empty()).unwrap_or(&p.refresh).to_string(); if initial && refresh.is_empty(){return Err("No renewable ChatGPT session was granted".into());} let expires=v["expires_in"].as_u64().filter(|x|*x>0).ok_or("Missing token lifetime")?;
    p.access=access;p.refresh=refresh;p.scope=scope;p.expires=now().saturating_add(expires);Ok(())
}
pub struct Status {pub busy:bool,pub notice:String,pub accounts:Vec<(usize,String,bool)>,pub active:Option<usize>}
pub fn status()->Status {let r=state().lock().unwrap();Status{busy:r.busy,notice:r.notice.clone(),accounts:r.store.profiles.iter().enumerate().map(|(i,p)|(i,format!("{} · {}",if p.email.is_empty(){"ChatGPT account"}else{&p.email},i+1),p.ready())).collect(),active:r.store.active}}
pub fn ready()->bool{let r=state().lock().unwrap();r.store.active.and_then(|i|r.store.profiles.get(i)).is_some_and(Profile::ready)}
pub fn fingerprint()->String { let r=state().lock().unwrap(); format!("chatgpt:{}:{}",r.store.active.map(|i|i.to_string()).unwrap_or_default(),r.revision) }
pub fn select(i:usize)->Result<(),String>{let mut r=state().lock().unwrap();if r.busy||!r.store.profiles.get(i).is_some_and(Profile::ready){return Err("Reconnect that account first".into());}r.store.active=Some(i);r.revision+=1;save(&r.store)}
pub fn begin_login(existing:Option<usize>)->Result<String,String>{
    let listener=TcpListener::bind(("127.0.0.1",0)).map_err(|_|"Cannot start local OAuth callback")?;listener.set_nonblocking(true).map_err(|_|"Cannot configure callback")?;
    let redirect=format!("http://127.0.0.1:{}/auth/callback",listener.local_addr().map_err(|_|"Cannot read callback address")?.port());
    let state_value=random()?;let nonce=random()?;let verifier=random()?;let challenge=B64.encode(Sha256::digest(verifier.as_bytes()));
    let mut r=state().lock().unwrap();if r.busy{return Err("An account operation is already running".into());}
    if r.store.host.is_empty(){r.store.host=host_id()?;save(&r.store)?;}
    let old=existing.and_then(|i|r.store.profiles.get(i).cloned());let client=old.as_ref().map(|p|p.client_id.as_str()).unwrap_or("dynamic_agent_client");
    let mut url=Url::parse("https://auth.openai.com/api/accounts/authorize").map_err(|_|"Invalid authorization URL")?;
    {let mut q=url.query_pairs_mut();q.extend_pairs([("client_id",client),("ext_agent_host_id",r.store.host.as_str()),("response_type","code"),("redirect_uri",&redirect),("scope",SCOPE),("resource",RESOURCE),("state",&state_value),("nonce",&nonce),("code_challenge_method","S256"),("code_challenge",&challenge)]);if old.is_none(){q.append_pair("agent_name_hint","Rustudio");}else if let Some(p)=&old{if !p.email.is_empty(){q.append_pair("login_hint",&p.email);}}}
    r.busy=true;r.notice="Finish signing in in your browser, then return to Rustudio.".into();drop(r);
    std::thread::spawn(move||{let result=login_worker(listener,&redirect,&state_value,&nonce,&verifier,old,existing);let mut r=state().lock().unwrap();r.busy=false;r.notice=match result{Ok(())=>"Connected. ChatGPT plan usage enabled.".into(),Err(e)=>e};});Ok(url.to_string())
}
fn login_worker(listener:TcpListener,redirect:&str,expected:&str,nonce:&str,verifier:&str,old:Option<Profile>,existing:Option<usize>)->Result<(),String>{
    let start=Instant::now();let (code,client)=loop{if start.elapsed()>Duration::from_secs(300){return Err("Sign-in timed out. Try again.".into());} let(mut sock,_)=match listener.accept(){Ok(s)=>s,Err(e) if e.kind()==std::io::ErrorKind::WouldBlock=>{std::thread::sleep(Duration::from_millis(100));continue;},Err(_)=>return Err("Callback listener failed".into())};let _=sock.set_read_timeout(Some(Duration::from_secs(2)));let _=sock.set_write_timeout(Some(Duration::from_secs(2)));let mut line=String::new();{use std::io::Read;let mut reader=BufReader::new(&mut sock).take(16384);if reader.read_line(&mut line).is_err(){continue;} let mut header=String::new();loop{header.clear();match reader.read_line(&mut header){Ok(0)|Err(_)=>break,Ok(_)=>if header=="\r\n"||header=="\n"{break;}}}}let target=line.split_whitespace().nth(1).unwrap_or("");if !line.starts_with("GET ")||!target.starts_with("/auth/callback?"){let _=sock.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");continue;}
        let u=Url::parse(&format!("http://127.0.0.1{target}")).map_err(|_|"Invalid callback")?;let q:std::collections::HashMap<_,_>=u.query_pairs().into_owned().collect();if q.get("state").map(String::as_str)!=Some(expected){let _=sock.write_all(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");continue;}
        let page="Return to Rustudio to see the sign-in result.";let _=write!(sock,"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{}",page.len(),page);if q.contains_key("error"){return Err("ChatGPT sign-in was declined or failed".into());}
        let c=q.get("client_id").cloned().or_else(||old.as_ref().map(|p|p.client_id.clone())).filter(|s|!s.is_empty()&&s!="dynamic_agent_client").ok_or("No issued client ID")?;if old.as_ref().is_some_and(|p|p.client_id!=c){return Err("OAuth client mismatch".into());}break(q.get("code").cloned().filter(|s|!s.is_empty()).ok_or("Missing OAuth code")?,c);};
    let v=request_token(&[("grant_type","authorization_code"),("client_id",&client),("code",&code),("code_verifier",verifier),("redirect_uri",redirect),("resource",RESOURCE)])?;
    let id=field(&v,"id_token")?;let identity=verify_identity(id,&client,nonce)?;let sub=field(&identity,"sub")?;if old.as_ref().is_some_and(|p|p.subject!=sub){return Err("The returned account differs from the selected account".into());}
    let mut p=Profile{client_id:client,subject:sub.into(),email:identity["email"].as_str().unwrap_or("").into(),id_token:id.into(),..Default::default()};apply_tokens(&mut p,&v,true)?;
    let mut r=state().lock().unwrap();let mut updated=Store{host:r.store.host.clone(),profiles:r.store.profiles.clone(),active:r.store.active};let i=if let Some(i)=existing{updated.profiles[i]=p;i}else{updated.profiles.push(p);updated.profiles.len()-1};updated.active=Some(i);save(&updated)?;r.store=updated;r.revision+=1;Ok(())
}
pub fn sign_out()->Result<(),String>{let mut r=state().lock().unwrap();if r.busy{return Err("Account operation in progress".into());}let i=r.store.active.ok_or("No selected account")?;r.busy=true;drop(r);std::thread::spawn(move||{let _guard=REFRESH.lock().unwrap();let p={state().lock().unwrap().store.profiles[i].clone()};let confirmed=(||->Option<bool>{if p.refresh.is_empty(){return Some(true);}let d=agent(15).get("https://auth.openai.com/.well-known/openid-configuration").call().ok()?;let v:Value=serde_json::from_str(&d.into_body().read_to_string().ok()?).ok()?;let ep=Url::parse(v["revocation_endpoint"].as_str()?).ok()?;if ep.scheme()!="https"||ep.host_str()!=Some("auth.openai.com"){return None;}let body=form(&[("token",&p.refresh),("token_type_hint","refresh_token"),("client_id",&p.client_id)]);Some(agent(15).post(ep.as_str()).header("Content-Type","application/x-www-form-urlencoded").send(body.as_bytes()).ok()?.status().as_u16()==200)})();let mut r=state().lock().unwrap();let p=&mut r.store.profiles[i];p.access.clear();p.refresh.clear();p.id_token.clear();p.scope.clear();p.expires=0;r.revision+=1;r.busy=false;let saved=save(&r.store).is_ok();r.notice=if !saved{"Local session file could not be updated. Disconnect the app in ChatGPT Settings."}else if confirmed==Some(true){"Signed out."}else{"Signed out locally. Remote revocation not confirmed; disconnect in ChatGPT Settings."}.into();});Ok(())}
fn access()->Result<String,String>{let _guard=REFRESH.lock().unwrap();let(i,mut p)={let r=state().lock().unwrap();if r.busy{return Err("Account operation in progress".into());}let i=r.store.active.ok_or("Connect ChatGPT in Assistant settings")?;(i,r.store.profiles.get(i).cloned().ok_or("No selected account")?)};if !p.ready(){return Err("Reconnect ChatGPT in Assistant settings".into());}if p.expires>now()+90{return Ok(p.access);}let v=request_token(&[("grant_type","refresh_token"),("client_id",&p.client_id),("refresh_token",&p.refresh),("resource",RESOURCE)])?;apply_tokens(&mut p,&v,false)?;let mut r=state().lock().unwrap();if r.busy||r.store.active!=Some(i){return Err("Account changed; retry request".into());}r.store.profiles[i]=p.clone();save(&r.store)?;Ok(p.access)}
pub fn models()->Result<Vec<ModelOption>,String>{let token=access()?;let r=agent(30).get("https://api.openai.com/v1/models").header("Authorization",format!("Bearer {token}")).call().map_err(|_|"ChatGPT model discovery failed")?;if r.status().as_u16()!=200{return Err(format!("ChatGPT model discovery HTTP {}",r.status().as_u16()));}let v:Value=serde_json::from_str(&r.into_body().read_to_string().map_err(|_|"Cannot read models")?).map_err(|_|"Invalid model catalog")?;parse_models(&v)}
fn parse_models(v:&Value)->Result<Vec<ModelOption>,String>{Ok(v["models"].as_array().ok_or("Missing ChatGPT model catalog")?.iter().filter(|m|m["visibility"]=="list").filter_map(|m|Some(ModelOption{id:m["slug"].as_str()?.into(),display_name:m["display_name"].as_str()?.into(),context_window:m["context_window"].as_u64()})).collect())}
fn request_body(model:&str,system:&str,messages:&[ApiMessage],tools:&[ToolDefinition])->Value{
    let mut input=Vec::new();for m in messages{let mut images=Vec::new();for b in &m.content{match b{ContentBlock::Text{text} if !text.is_empty()=>input.push(json!({"role":if m.role=="assistant"{"assistant"}else{"user"},"content":text})),ContentBlock::Image{mime_type,data}=>input.push(json!({"role":"user","content":[{"type":"input_image","image_url":format!("data:{mime_type};base64,{data}")}]})),ContentBlock::ToolUse{id,name,input:args,..}=>input.push(json!({"type":"function_call","call_id":id,"namespace":"rustudio","name":name,"arguments":args.to_string()})),ContentBlock::ToolResult{id,content,..}=>{let text=content.iter().filter_map(|v|v["text"].as_str()).collect::<Vec<_>>().join("\n");input.push(json!({"type":"function_call_output","call_id":id,"output":if text.is_empty(){"OK"}else{&text}}));for v in content{if v["type"]=="image"{if let Some(d)=v["data"].as_str(){let mime=v["mimeType"].as_str().unwrap_or("image/jpeg");images.push(json!({"role":"user","content":[{"type":"input_image","image_url":format!("data:{mime};base64,{d}")}]}));}}}},_=>{}}}input.extend(images);}
    let functions:Vec<_>=tools.iter().map(|t|json!({"type":"function","name":t.name,"description":t.description,"parameters":t.input_schema,"strict":false})).collect();let mut body=json!({"model":model,"instructions":system,"input":input,"store":false,"stream":true});if !functions.is_empty(){body["tools"]=json!([{"type":"namespace","name":"rustudio","description":"Local Rustudio editor tools","tools":functions}]);}body
}
pub fn stream<F:FnMut(StreamEvent)>(model:&str,system:&str,messages:&[ApiMessage],tools:&[ToolDefinition],cancel:&std::sync::Arc<std::sync::atomic::AtomicBool>,mut emit:F)->Result<(),String>{
    use std::sync::atomic::Ordering;
    let token=access()?;let body=request_body(model,system,messages,tools).to_string();let r=agent(300).post("https://api.openai.com/v1/responses").header("Authorization",format!("Bearer {token}")).header("Content-Type","application/json").send(body.as_bytes()).map_err(|_|"ChatGPT request failed")?;let status=r.status().as_u16();if status!=200{return Err(format!("ChatGPT HTTP {status}. Check account and usage limits."));}
    emit(StreamEvent::MessageStart{metadata:StreamMetadata{model_name:Some(model.into()),agentic_mode:Some(false)}});let mut reader=BufReader::new(r.into_body().into_reader());let mut line=String::new();let mut text_open=false;
    loop{if cancel.load(Ordering::Relaxed){return Ok(());}line.clear();if reader.read_line(&mut line).map_err(|_|"ChatGPT stream interrupted")?==0{break;}let Some(data)=line.trim().strip_prefix("data:").map(str::trim) else{continue;};if data=="[DONE]"{break;}let v:Value=serde_json::from_str(data).map_err(|_|"Invalid ChatGPT stream event")?;match v["type"].as_str().unwrap_or(""){
        "response.output_text.delta"|"response.refusal.delta"=>{if let Some(t)=v["delta"].as_str(){if !text_open{emit(StreamEvent::ContentStart{content_id:0,block_type:"text".into(),tool_id:None,tool_name:None,thought_signature:None});text_open=true;}emit(StreamEvent::TextDelta{content_id:0,text:t.into()});}},
        "response.failed"|"response.incomplete"|"error"=>return Err(format!("ChatGPT response did not complete ({}). Check Manage usage.",v["response"]["error"]["code"].as_str().unwrap_or("request failed"))),
        "response.completed"=>{if text_open{emit(StreamEvent::ContentEnd{content_id:0});}let response=&v["response"];let output=response["output"].as_array().ok_or("Missing completed response output")?;let mut calls=Vec::new();for item in output{if item["type"]=="function_call"{let id=field(item,"call_id")?;let name=field(item,"name")?;let name=name.strip_prefix("rustudio.").unwrap_or(name);if !tools.iter().any(|t|t.name==name){return Err("ChatGPT requested an unknown editor tool".into());}let args=field(item,"arguments")?;let _:Value=serde_json::from_str(args).map_err(|_|"Invalid tool arguments")?;calls.push((id,name,args));}}for(i,(id,name,args))in calls.iter().enumerate(){let cid=i+1;emit(StreamEvent::ContentStart{content_id:cid,block_type:"tool_use".into(),tool_id:Some((*id).into()),tool_name:Some((*name).into()),thought_signature:None});emit(StreamEvent::JsonDelta{content_id:cid,json_delta:(*args).into()});emit(StreamEvent::ContentEnd{content_id:cid});}emit(StreamEvent::Usage{input_tokens:response["usage"]["input_tokens"].as_u64(),output_tokens:response["usage"]["output_tokens"].as_u64(),cache_read_tokens:response["usage"]["input_tokens_details"]["cached_tokens"].as_u64()});emit(StreamEvent::MessageDelta{stop_reason:Some(if calls.is_empty(){"message_end"}else{"tool_use"}.into())});emit(StreamEvent::MessageStop);return Ok(());},_=>{}}}
    Err("ChatGPT stream ended before response.completed".into())
}
#[cfg(test)] mod tests {use super::*;#[test]fn catalog_filters_hidden(){let v=json!({"models":[{"slug":"a","display_name":"A","visibility":"list"},{"slug":"b","display_name":"B","visibility":"hidden"}]});assert_eq!(parse_models(&v).unwrap()[0].id,"a");assert_eq!(parse_models(&v).unwrap().len(),1);}#[test]fn request_is_stateless(){let v=request_body("m","s",&[],&[]);assert_eq!(v["store"],false);assert_eq!(v["stream"],true);assert!(v.get("previous_response_id").is_none());}#[test]fn denied_scope_rejected(){assert!(apply_tokens(&mut Profile::default(),&json!({"token_type":"Bearer","scope":"openid","access_token":"fake","expires_in":3600}),true).is_err());}}
