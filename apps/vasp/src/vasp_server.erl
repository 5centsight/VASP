-module(vasp_server).

-export([sip_route/5, sip_invite/2, sip_bye/2, sip_info/2, sip_refer/3, sip_refer_update/3]).
-export([srv_init/2, srv_handle_cast/3, srv_handle_call/4, srv_handle_info/3]).

-include_lib("nksip/include/nksip.hrl").
-include_lib("nksip/include/nksip_call.hrl").
-include_lib("nkserver/include/nkserver_module.hrl").

%%%% ---------------------------- NkSIP CALLBACKS ----------------------------

%% @doc Routes SIP requests, either processing locally or proxying.
-spec sip_route(nksip:scheme(), binary(), binary(), nksip:request(), nksip:call()) -> 
    process | {proxy, ruri, [record_route]}.

sip_route(_, _, _, Req, _) ->
    case nksip_request:is_local_ruri(Req) of
        true ->
            process;
        false ->
            {proxy, ruri, [record_route]}
    end.

%% @doc Activate SIP REFER plugin.
-spec sip_refer(nksip:uri(), nksip:request(), nksip:call()) -> boolean().

sip_refer(_, _, _) -> true.

%% @doc Handles SIP REFER requests.
-spec sip_refer_update(nksip:handle(), init | active | terminated | {notify, binary()}, nksip:call()) -> ok.

sip_refer_update(_, Status, Call) ->
    station_manager:stop_stream(Call#call.call_id),
    lager:info("REFER status changed: ~p", [Status]),
    ok.

%% @doc Handles SIP BYE requests. Kills the stream, remove data.
-spec sip_bye(nksip:request(), nksip:call()) -> {reply, ok}.

sip_bye(Req, _) ->
    {ok, CallId} = nksip_request:header(<<"call-id">>, Req),
    lager:info("Sent BYE to dialog"),
    station_manager:stop_stream(CallId),
    gen_server:cast(?MODULE, {remove_call_id, CallId}),
    {reply, ok}.

%% @doc Handles SIP INVITE requests.
-spec sip_invite(nksip:request(), nksip:call()) -> noreply.

sip_invite(Req, Call) ->
    {ok, Uri} = nksip_request:header(<<"to">>, Req),
    lager:info("Target URI is ~p", [Uri]),
    {User, _, _} = extract_uri_components(Uri),
    {ok, Body} = nksip_request:body(Req),
    case nksip_sdp:is_sdp(Body) of
        true ->
            {ok, Handle} = nksip_request:get_handle(Req),
            SDP = nksip_sdp:increment(Body#sdp{vsn=Body#sdp.vsn+1000}),
            {_, _, Ip} = Body#sdp.connect,
            [SDP_M | _] = SDP#sdp.medias,
            Port = SDP_M#sdp_m.port,
            spawn_link(
                fun() ->
                    nksip_request:reply(ringing, Handle),
                    nksip_request:reply({ok, [{body, SDP}]}, Handle)
                end),
            start_station(Call#call.call_id, User, Ip, Port),
            noreply;
        false ->
            nksip_request:reply(decline, Req),
            noreply
    end.

%% @doc Handles SIP INFO requests containing DTMF tones.
-spec sip_info(nksip:request(), nksip:call()) -> noreply | {reply, ok}.

sip_info(Req, Call) ->
    case {nksip_request:header(<<"call-id">>, Req), nksip_request:body(Req)} of
        {{ok, CallId}, {ok, Body}} ->
            {ok, Dialog} = nksip_dialog:get_dialog(Req, Call),
            parse_dtmf_body(Body, CallId, Dialog);
        {{ok, CallId}, _} ->
            lager:warning("SIP INFO: No body (Call-ID = ~p)", [CallId]),
            noreply;
        _ ->
            lager:warning("SIP INFO: Missing Call-ID or body"),
            noreply
    end.

%% @doc Initializes the server state.
-spec srv_init(any(), map()) -> {ok, map()} | {ok, map(), timeout()} | {stop, term()}.

srv_init(_, State) ->
    {ok, State}.

%% @doc Adds Dialog's CallId in State.
srv_handle_cast({set_call_id, CallId}, _, State) ->
    NewState = State#{CallId => #{mode => undefined, digits => <<>>}},
    {noreply, NewState};

%% @doc Removes Dialog's CallId from State.
srv_handle_cast({remove_call_id, CallId}, _, State) ->
    NewState = maps:remove(CallId, State),
    {noreply, NewState};

%% @doc Any other cast.
srv_handle_cast(_, _, State) -> {noreply, State}.

%% @doc Activate saving DTMF digits for particular CallId in State. Further digits will be added to State.
srv_handle_call({set_dtmf_mode, CallId, Mode}, _, _, State) ->
    NewState = State#{CallId := #{mode => Mode, digits => <<>>}},
    lager:info("DTMF[~p]: Mode set to ~p", [CallId, Mode]),
    {reply, {reply, ok}, NewState};

%% @doc Adds DTMF digit for particular CallId to sequence in State.
srv_handle_call({add_dtmf_digit, CallId, Digit}, _, _, State) ->
    #{CallId := #{mode := Mode, digits := Digits}} = State,
    case Mode of
        star ->
            NewDigits = <<Digits/binary, Digit/binary>>,
            NewState = State#{CallId := #{mode => Mode, digits => NewDigits}},
            lager:info("DTMF[~p]: Stored digit ~p => ~p", [CallId, Digit, NewDigits]),
            {reply, {reply, ok}, NewState};
        _ ->
            lager:info("DTMF[~p]: Ignored digit ~p (not in star mode)", [CallId, Digit]),
            {reply, {reply, ok}, State}
    end;

%% @doc Applyes existed DTMF sequence sequence in State by starting REFER process.
srv_handle_call({apply_dtmf_code, CallId, Dialog}, _, _, State) ->
    #{CallId := #{digits := Digits, mode := _}} = State,
    CodeStr = binary_to_list(<<Digits/binary>>),
    Station = case CodeStr of
        "1" -> get_station(CallId, fun station_db:next_number/1);
        "2" -> get_station(CallId, fun station_db:previous_number/1);
        _ when length(CodeStr) > 0 -> check_station(list_to_binary(CodeStr))
    end,
    lager:info("DTMF[~p]: Applying code *~s#", [CallId, CodeStr]),
    {ok, LocalIp} = application:get_env(vasp_sup, local_ip),
    {ok, LocalPort} = application:get_env(vasp_sup, local_port),
    Uri = <<"sip:", Station/binary, "@", LocalIp/binary, ":", LocalPort/binary>>,
    spawn_link(
        fun() ->
            nksip_uac:refer(Dialog, [{refer_to, binary_to_list(Uri)}])
        end
    ),
    NewState = State#{CallId := #{mode => undefined, digits => <<>>}},
    {reply, {reply, ok}, NewState};

%% @doc: Any other synchronous user calls.
srv_handle_call(_, _, _, State) ->
    {noreply, State}.

%% @doc Any other messages.
srv_handle_info(_, _, State) -> {noreply, State}.

%%% ---------------------------- INTERNAL FUNCTIONS ----------------------------

start_station(CallId, User, Ip, Port) ->
    Numstr = check_station(User),
    gen_server:cast(?MODULE, {set_call_id, CallId}),
    station_manager:start_stream(Numstr, CallId, Ip, Port).

parse_dtmf_body(Body, CallId, Dialog) ->
    case re:run(Body, <<"Signal=(.)">>, [{capture, [1], binary}]) of
        {match, [<<"*">>]} ->
            gen_server:call(?MODULE, {set_dtmf_mode, CallId, star});
        {match, [<<"#">>]} ->
            gen_server:call(?MODULE, {apply_dtmf_code, CallId, Dialog});
        {match, [Digit]} ->
            gen_server:call(?MODULE, {add_dtmf_digit, CallId, Digit});
        nomatch ->
            {reply, ok}
    end.

check_station(Num) ->
    case station_db:get_station(Num) of
        {ok, _} -> Num;
        not_found -> 
            lager:warning("Station *~s# not found", [Num]),
            <<"1000">>
    end.

get_station(CallId, DirectionFun) ->
    case station_manager:get_station(CallId) of
        {ok, Current} ->
            lager:info("DTMF[~p]: Current station: ~p", [CallId, Current]),
            case DirectionFun(Current) of
                {ok, New} -> 
                    lager:info("DTMF[~p]: Select station ~s", [CallId, New]),
                    New;
                {error, _} -> 
                    lager:warning("DTMF[~p]: Failed to get station", [CallId]),
                    <<"1000">>
            end;
        {error, not_found} ->
            lager:warning("DTMF[~p]: No current station found", [CallId]),
            <<"1000">>
    end.

extract_uri_components(Header) ->
    case re:run(Header, 
               <<"^(?:<)?sip:([^@>]+)@([^:>]+)(?::([0-9]+))?(?:>)?">>, 
               [{capture, [1,2,3], binary}]) 
    of
        {match, [User, Domain, Port]} -> 
            {User, Domain, Port}
    end.