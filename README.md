# VoIp Audio Stream Player (VASP)
The application is a SIP server that receives calls from SIP subscribers and plays audio streams for them.  
When DTMF commands are sent (for example, `*1#` or `*2#`), it switches to the next or previous station respectively.  
It is also possible to switch to a specific station by sending DTMF commands of the form `*Num#`, where `Num` is the number of the desired station.  
The administrator manages the stream configuration via HTTP API, with the ability to view, add, and delete stations from the database.

## Twinkle Configuration
Domain: Current IP

Disable Auto-Registration  
In the SIP profile settings, uncheck the "Enable Register" box.

Transport / NAT  
Set Transport: UDP

RTP / DTMF  
DTMF Transport: Out-of-band SIP INFO.

Other parameters can be left as default.

## Configuration Files
VASP SIP port and IP settings are configured in `config/sys.config`. Default stations list (ids: 1000, 1001) and admin's acc credentials are configured in `priv/station.config`.

## Startup
Before the first run, mark the script files as executable.
```
chmod +x build-image.sh run-container.sh 
```
Subsequently
```
./build-image.sh 
./run-container.sh
```

## HTTP Requests

| Method | Request | Description |
| :--- | :--- | :--- |
| POST | /login | Authorization. The request body must contain the fields login and password: `{"login": "admin", "password": "1111"}`. The values are loaded from `station.config`, also `sys.config` stores the `secret_token`. |
| GET | /stations | Displays a list of existing stations |
| GET | /get_order | Displays the order of stations for "scrolling" |
| DELETE | /delete_station/ID | Deletes a station by ID |
| POST | /set_station | Adds a station. The request body must contain the fields `id` and `url`, for example: `{"id": 1012, "url": "https://stations.com/stream"}` |