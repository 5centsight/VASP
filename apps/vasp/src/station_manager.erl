-module(station_manager).

-behaviour(gen_server).

-export([start_link/0, start_stream/4, stop_stream/1, get_station/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

%%% ---------------------------- PUBLIC API ----------------------------

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

start_stream(StationId, CallId, Ip, Port) ->
    gen_server:call(?MODULE, {start_stream, StationId, CallId, Ip, Port}).

stop_stream(CallId) ->
    gen_server:call(?MODULE, {stop_stream, CallId}).

get_station(CallId) ->
    gen_server:call(?MODULE, {get_station, CallId}).

%%% ---------------------------- GEN_SERVER CALLBACKS ----------------------------

init([]) ->
    {ok, #{}}.

handle_call({start_stream, StationId, CallId, Ip, OsPort}, _, State) ->
    case station_db:get_station_url(StationId) of
        {ok, URL} ->
            {ok, ErlPort} = spawn_ffmpeg(URL, Ip, OsPort),
            NewState = State#{CallId => #{erlport => ErlPort, station => StationId}},
            {reply, ok, NewState};
        not_found ->
            lager:warning("STATION[~p]: Station ~p not found", [CallId, StationId]),
            {reply, {error, not_found}, State}
    end;

handle_call({stop_stream, CallId}, _, State) ->
    NewState = kill_ffmpeg(CallId, State),
    {reply, ok, NewState};

handle_call({get_station, CallId}, _, State) ->
    case maps:get(CallId, State) of
        #{erlport := _, station := StationId} ->
            {reply, {ok, StationId}, State};
        _ ->
            {reply, {error, not_found}, State}
    end;

handle_call(_, _, State) ->
    {reply, ok, State}.

handle_cast(_, State) ->
    {noreply, State}.

handle_info(_, State) ->
    {noreply, State}.

terminate(_, State) ->
    lists:foreach(fun({CallId, _}) -> kill_ffmpeg(CallId, State) end, maps:to_list(State)),
    ok.

code_change(_, State, _) ->
    {ok, State}.

%%% ---------------------------- INTERNAL FUNCTIONS ----------------------------

spawn_ffmpeg(URLBin, Ip, OsPort) ->
    URL = binary_to_list(URLBin),
    Cmd = "ffmpeg -re -loglevel panic -i \"" ++ URL ++ "\" -vn -acodec pcm_alaw -ac 1 -ar 8000 -payload_type 8 -f rtp -sdp_file \"/tmp/1000.sdp\" rtp://"++ binary_to_list(Ip) ++":" ++ integer_to_list(OsPort),
    ErlPort = open_port({spawn, Cmd}, []),
    {ok, ErlPort}.

kill_ffmpeg(CallId, State) ->
    case maps:get(CallId, State, undefined) of
        #{erlport := ErlPort} when is_port(ErlPort) ->
            {os_pid, OsPid} = erlang:port_info(ErlPort, os_pid),
            os:cmd("kill -9 " ++ integer_to_list(OsPid)),
            maps:remove(CallId, State);
        _ ->
            State
    end.
