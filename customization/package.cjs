const fs=require('node:fs');
const path=require('node:path');
const crypto=require('node:crypto');
const config=require('./config.json');
const upstream=require('./upstream.json');
const arch=process.env.CUSTOM_ARCH;
if(!['arm64-v8a','universal'].includes(arch))throw new Error('Unknown architecture');
const version=upstream.version+(config.versionSuffix?'-'+config.versionSuffix:'');
const apks=fs.readdirSync('dist').filter(x=>x.endsWith('.apk'));
if(apks.length!==1)throw new Error('Expected exactly one APK');
fs.mkdirSync('out-apk',{recursive:true});
const filename='Bettbox-'+version+'-android-'+arch+'.apk';
const data=fs.readFileSync(path.join('dist',apks[0]));
fs.writeFileSync(path.join('out-apk',filename),data);
const sha256=crypto.createHash('sha256').update(data).digest('hex');
fs.writeFileSync(path.join('out-apk','SHA256SUMS'),sha256+'  '+filename+String.fromCharCode(10));
fs.writeFileSync(path.join('out-apk','build-info.json'),JSON.stringify({
  version,versionCode:config.versionCode,applicationId:config.applicationId,
  arch,commit:process.env.BUILD_COMMIT,upstream,sha256,
  runtimeValidation:'not performed by CI; physical Android validation required',
},null,2));
console.log('Packaged '+filename);
