/**
 * Maps for the assistant: find places and plan a route, answered with Google
 * Maps links that open in the Google Maps app on the iPhone. Places come from
 * OpenStreetMap's Nominatim and route estimates from the OSRM demo router, so
 * no Google key or paid plan is needed; times are without live traffic.
 */
export const MAPS_TOOLS=["hub_maps"] as const;
export type TravelMode="driving"|"walking"|"bicycling"|"transit";
export interface Place {name:string;address:string;lat:number;lon:number;mapsUrl:string}

const UA="HUB-personal-assistant/1.0 (maps lookups for one user)";

export function googleMapsSearchUrl(query:string,place?:{lat:number;lon:number}){
  const q=place?`${place.lat.toFixed(6)},${place.lon.toFixed(6)}`:query;
  return `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(q)}`;
}
export function googleMapsDirectionsUrl(to:string,from?:string,mode:TravelMode="driving"){
  const params=new URLSearchParams({api:"1",destination:to,travelmode:mode});
  if(from)params.set("origin",from);
  return `https://www.google.com/maps/dir/?${params.toString()}`;
}

/** "1 h 25 min", "12 min". */
export function formatDuration(seconds:number){
  const minutes=Math.max(1,Math.round(seconds/60)),h=Math.floor(minutes/60),m=minutes%60;
  return h?`${h} h${m?` ${m} min`:""}`:`${m} min`;
}

type Fetcher=(url:string,init:RequestInit)=>Promise<Response>;

export class MapsService {
  #last=0;
  constructor(readonly fetcher:Fetcher=fetch,readonly wait=(ms:number)=>new Promise(r=>setTimeout(r,ms))){}

  async #json(url:string,signal?:AbortSignal){
    // Nominatim asks for at most one request a second.
    const gap=1100-(Date.now()-this.#last);if(gap>0)await this.wait(gap);this.#last=Date.now();
    const response=await this.fetcher(url,{headers:{"user-agent":UA,accept:"application/json","accept-language":"tr,en"},signal:signal?AbortSignal.any([signal,AbortSignal.timeout(12000)]):AbortSignal.timeout(12000)});
    if(!response.ok)throw Error(`The map service answered ${response.status}. Try again in a moment.`);
    return response.json();
  }

  async search(query:string,limit=5,signal?:AbortSignal):Promise<Place[]>{
    const q=query.replace(/\s+/g," ").trim().slice(0,200);if(!q)throw Error("Say which place to look for.");
    const rows=await this.#json(`https://nominatim.openstreetmap.org/search?format=jsonv2&addressdetails=0&limit=${Math.min(8,Math.max(1,limit))}&q=${encodeURIComponent(q)}`,signal);
    return (Array.isArray(rows)?rows:[]).map((r:any)=>{
      const lat=Number(r.lat),lon=Number(r.lon),address=String(r.display_name??"").slice(0,300),name=String(r.name||address.split(",")[0]||q).slice(0,120);
      return {name,address,lat,lon,mapsUrl:googleMapsSearchUrl(`${name} ${address}`,{lat,lon})};
    }).filter(p=>Number.isFinite(p.lat)&&Number.isFinite(p.lon));
  }

  /** A route estimate between two places, plus the Google Maps link for live directions. */
  async directions(input:{to:string;from?:string;mode?:TravelMode},signal?:AbortSignal){
    const mode=input.mode??"driving";
    const result:any={mapsUrl:googleMapsDirectionsUrl(input.to,input.from,mode),mode};
    if(!input.from){result.note="No starting point given: Google Maps starts from the phone's own location.";return result;}
    if(mode==="transit"){result.note="Public transport times come from Google Maps itself; open the link.";return result;}
    const [from]=await this.search(input.from,1,signal),[to]=await this.search(input.to,1,signal);
    if(!from||!to){result.note="One of the places could not be found on the map; the link still works in Google Maps.";return result;}
    // The public router only has the road network for cars; walking and
    // cycling times come from that distance at an even pace.
    const route=await this.#json(`https://router.project-osrm.org/route/v1/driving/${from.lon},${from.lat};${to.lon},${to.lat}?overview=false`,signal);
    const best=route?.routes?.[0];
    Object.assign(result,{from:from.address,to:to.address});
    if(best&&Number.isFinite(best.duration)&&Number.isFinite(best.distance)){
      result.distanceKm=Math.round(best.distance/100)/10;
      result.estimate=formatDuration(mode==="walking"?best.distance/1.35:mode==="bicycling"?best.distance/4.5:best.duration);
      result.note="Estimate without live traffic; Google Maps shows the current time.";
    }else result.note="No route estimate; the Google Maps link still works.";
    return result;
  }
}

export const MAPS_GUIDE=`For places, addresses, opening routes or "how long to get to …", use hub_maps: search finds places, directions gives a route estimate and a Google Maps link. Give the user the mapsUrl as a markdown link (it opens in the Google Maps app on their iPhone) and say that times are estimates without live traffic. For opening hours, ratings or reviews, search the web as well.`;

export function installMaps(ctx:any,service=new MapsService()){
  const off:(()=>void)[]=[];
  const remove=ctx.tools?.register?.({name:"hub_maps",
    description:"Find places and plan routes. search: places matching a name or address (name, address, Google Maps link). directions: from (optional; without it Google Maps uses the phone's location) and to, mode driving/walking/bicycling/transit; returns a Google Maps directions link and, when both ends are known, distance and an estimated time without live traffic. Always give the user the mapsUrl link.",
    parameters:{type:"object",properties:{action:{type:"string",enum:["search","directions"]},query:{type:"string",maxLength:200},
      from:{type:"string",maxLength:200},to:{type:"string",maxLength:200},mode:{type:"string",enum:["driving","walking","bicycling","transit"]},limit:{type:"integer",minimum:1,maximum:8}},required:["action"],additionalProperties:false},
    output:{schema:{type:"string"},render:(_a:any,v:any)=>[{type:"text",text:String(v)}]},
    async execute(args:any,exec:any){
      if(args.action==="search")return JSON.stringify({places:await service.search(String(args.query??""),args.limit??5,exec?.signal)});
      if(args.action==="directions"){
        if(!String(args.to??"").trim())throw Error("Say where to go.");
        return JSON.stringify(await service.directions({to:String(args.to).trim(),from:String(args.from??"").trim()||undefined,mode:args.mode},exec?.signal));
      }
      throw Error("Use search or directions.");
    }});
  if(typeof remove==="function")off.push(remove);
  const offPrompt=ctx.systemPrompt?.section?.({name:"hub:maps-guide",order:94,text:(context:any)=>context.scope?.id?.startsWith?.("hub-memory-")?"":MAPS_GUIDE});
  if(typeof offPrompt==="function")off.push(offPrompt);
  return ()=>off.forEach(f=>f());
}
