import test from 'node:test';
import assert from 'node:assert/strict';
import {MapsService,googleMapsDirectionsUrl,formatDuration,installMaps} from '../packages/harness-overlay/src/host/maps.ts';

const places={
  'Adana Merkez Park':{lat:'36.9914',lon:'35.3308',display_name:'Merkez Park, Seyhan, Adana, Türkiye',name:'Merkez Park'},
  'Mersin':{lat:'36.8121',lon:'34.6415',display_name:'Mersin, Türkiye',name:'Mersin'},
};
function fakeFetch(calls){
  return async(url,init)=>{
    calls.push(url);assert.match(init.headers['user-agent'],/^HUB-personal-assistant/,'Nominatim needs an identifying user agent');
    const parsed=new URL(url);
    if(parsed.hostname==='nominatim.openstreetmap.org'){const hit=places[parsed.searchParams.get('q')];return Response.json(hit?[hit]:[]);}
    if(parsed.hostname==='router.project-osrm.org')return Response.json({routes:[{duration:4980,distance:81234}]});
    throw Error('unexpected '+url);
  };
}

test('maps: places come with Google Maps links, routes with an honest estimate',async()=>{
  const calls=[],service=new MapsService(fakeFetch(calls),async()=>{});
  const [park]=await service.search('Adana Merkez Park');
  assert.equal(park.name,'Merkez Park');assert.match(park.mapsUrl,/^https:\/\/www\.google\.com\/maps\/search\/\?api=1&query=36\.991400%2C35\.330800$/);
  const route=await service.directions({from:'Adana Merkez Park',to:'Mersin'});
  assert.equal(route.estimate,'1 h 23 min');assert.equal(route.distanceKm,81.2);assert.match(route.note,/without live traffic/);
  assert.equal(route.mapsUrl,'https://www.google.com/maps/dir/?api=1&destination=Mersin&travelmode=driving&origin=Adana+Merkez+Park');
  const walk=await service.directions({from:'Adana Merkez Park',to:'Mersin',mode:'walking'});assert.equal(walk.estimate,'16 h 43 min');
  const here=await service.directions({to:'Mersin'});assert.match(here.note,/phone's own location/);assert.equal(here.estimate,undefined);
  const lost=await service.directions({from:'Nowhere',to:'Mersin'});assert.match(lost.note,/could not be found/);
  assert.equal(googleMapsDirectionsUrl('A','B','transit'),'https://www.google.com/maps/dir/?api=1&destination=A&travelmode=transit&origin=B');
  assert.equal(formatDuration(59),'1 min');assert.equal(formatDuration(3600),'1 h');
  await assert.rejects(service.search('   '),/which place/);
});

test('maps: the assistant gets one tool and a short guide',async()=>{
  const tools=new Map();let guide;
  const off=installMaps({tools:{register:t=>{tools.set(t.name,t);return()=>tools.delete(t.name);}},systemPrompt:{section:s=>{guide=s;return()=>{};}}},new MapsService(fakeFetch([]),async()=>{}));
  const result=JSON.parse(await tools.get('hub_maps').execute({action:'directions',to:'Mersin',from:'Adana Merkez Park'},{}));
  assert.equal(result.estimate,'1 h 23 min');
  assert.match(guide.text({scope:{id:'chat'}}),/hub_maps/);assert.equal(guide.text({scope:{id:'hub-memory-x'}}),'');
  await assert.rejects(tools.get('hub_maps').execute({action:'directions'},{}),/where to go/);
  off();assert.equal(tools.size,0);
});
