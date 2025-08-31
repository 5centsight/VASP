-module(http_handler).

-export([start/0]).
-export([init/2, handler/4, reply/3]).

%% @doc Starts HTTP server on port 8080
%% @spec start() -> {ok, pid()}
start() ->
    Dispatch = cowboy_router:compile([
        {'_', [
            {"/login", http_handler, [login]},
            {"/stations", http_handler, [stations]},
            {"/get_order", http_handler, [get_order]},
            {"/del_station/[...]", http_handler, [del_station]},
            {"/set_station/[...]", http_handler, [set_station]}
        ]}
    ]),
    {ok, _} = cowboy:start_clear(http, [{port, 8080}], #{
        env => #{dispatch => Dispatch}
    }).

init(Req, [login]) ->
    Method = cowboy_req:method(Req),
    handler(Method, [login], [], Req),
    {ok, Req, [login]};
init(Req, State) ->
    case is_authorized(Req) of
        true ->
            Method = cowboy_req:method(Req),
            PathInfo = cowboy_req:path_info(Req),
            handler(Method, State, PathInfo, Req),
            {ok, Req, State};
        false ->
            Req2 = reply(401, <<"Unauthorized">>, Req),
            {ok, Req2, State}
    end.

is_authorized(Req) ->
    {ok, Token} = application:get_env(http_handler, api_token),
    case cowboy_req:header(<<"authorization">>, Req) of
        <<"Bearer ", Token/binary>> -> true;
        _ -> false
    end.

%% @doc Handles login request and returns API token
%% @spec handler(<<"POST">>, [login], [], Req :: cowboy_req:req()) -> ok
handler(<<"POST">>, [login], _, Req) ->
    {ok, Body, _} = cowboy_req:read_body(Req),
    case jsone:decode(Body) of
        #{<<"login">> := Login, <<"password">> := Password} ->
            case station_db:check_admin(Login, Password) of
                true ->
                    {ok, Token} = application:get_env(http_handler, api_token),
                    lager:debug("Autorized"),
                    reply(200, Token, Req);
                _ ->
                    lager:debug("Invalid credentials"),
                    reply(401, <<"Invalid credentials">>, Req)
            end;
        _ ->
            lager:debug("Bad request"),
            reply(400, <<"Bad request">>, Req)
    end,
    ok;

%% @doc Handles station creation/update stations
%% @spec handler(<<"POST">>, [set_station], [], Req :: cowboy_req:req()) -> ok
handler(<<"POST">>, [set_station], _, Req) ->
    lager:debug("Request to set station"),
    {ok, Body, _} = cowboy_req:read_body(Req),
        case Decoded = jsone:decode(Body) of
            #{<<"id">> := Id, <<"url">> := Url} when (Id =/= undefined) or (Url =/= undefined) ->
                {Code, Result} =
                    case station_db:set_station(Id, Url) of
                        ok ->
                            lager:debug("Station ~p set to database", [{Id, Url}]),
                            {200, <<"Success. Station set to database">>};
                        _ ->
                            lager:debug("Something went wrong, ~p", [{Id, Url}]),
                            {400, <<"Fail. Record does not set in database">>}
                    end,
                    reply(Code, Result, Req);
            _ ->
                lager:debug("Required fields are missing in the request body ~p", [Decoded]),
                reply(400, <<"Fail. Required field missing">>, Req)
        end,
    ok;

%% @doc Handles station deletion
%% @spec handler(<<"DELETE">>, [del_station], [Id :: binary()], Req :: cowboy_req:req()) -> ok
handler(<<"DELETE">>, [del_station], [Id], Req) ->
    lager:debug("Station delete request"),
    {Code, Result} =
        case station_db:delete_station(Id) of
            ok ->
                lager:debug("Station ~p deleted", [Id]),
                {200, <<"Success. Station deleted">>};
            _ ->
                lager:debug("Fail. Required field missing"),
                {400, <<"Fail. Required field missing">>}
        end,
    reply(Code, Result, Req),   
    ok;

%% @doc Returns current order list of stations
%% @spec handler(<<"GET">>, [get_order], [], Req :: cowboy_req:req()) -> ok
handler(<<"GET">>, [get_order], _, Req) ->
    lager:debug("Order list requested"),
    {Code, Result} =
       case OrderList = station_db:list_order() of
          {error, _} ->
                lager:debug("Fail. Wrong additional field"),
                {400, <<"Fail. Wrong additional field">>};
            _ ->
                lager:debug("Order list returned ~p", [OrderList]),
                {200, OrderList}
        end,
    reply(Code, Result, Req),
    ok;

%% @doc Returns list of all stations
%% @spec handler(<<"GET">>, [stations], [], Req :: cowboy_req:req()) -> ok
handler(<<"GET">>, [stations], _, Req) ->
    lager:debug("Stations list requested"),
    StationList = station_db:list_stations(),
    reply(200, StationList, Req),
    lager:debug("Station list returned ~p", [StationList]),
    ok;

%% @doc Default handler for unsupported methods
%% @spec handler(Method :: binary(), Path :: list(), Args :: list(), Req :: cowboy_req:req()) -> ok
handler(_AnyMethod, _AnyState, _AnyPath, Req) ->
    lager:debug("Not Found"),
    reply(404, <<"Not Found">>, Req),
    ok.

reply(Code, Message, Req) when is_binary(Message) ->
    cowboy_req:reply(
        Code,
        #{<<"content-type">> => <<"text/plain">>},
        Message,
        Req
    );
reply(Code, Message, Req) ->
    cowboy_req:reply(
        Code,
        #{<<"content-type">> => <<"application/json">>},
        jsone:encode(Message),
        Req
    ).