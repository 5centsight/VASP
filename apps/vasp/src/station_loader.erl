-module(station_loader).

-behaviour(gen_server).

-include_lib("vasp/include/station.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2, handle_info/2]).
-export([terminate/2, code_change/3]).

%%% ---------------------------- GEN_SERVER CALLBACKS ----------------------------

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    ConfigPath = filename:join(code:priv_dir(vasp), "station.config"),
    case file:consult(ConfigPath) of
        {ok, [InnerConfig]} ->
            load_admin_user(InnerConfig),
            load_stations(InnerConfig);
        {error, Reason} ->
            lagger:error("Failed to read station.config: ~p", [Reason])
    end,
    {ok, #{}}.

handle_call(_, _From, State) -> {reply, ok, State}.
handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.
terminate(_, _) -> ok.
code_change(_, State, _) -> {ok, State}.

%%% ---------------------------- INTERNAL FUNCTIONS ----------------------------

load_admin_user(InnerConfig) ->
    case proplists:get_value(admin_user, InnerConfig) of
        AdminMap when is_map(AdminMap) ->
            Login = maps:get(login, AdminMap),
            Password = maps:get(password, AdminMap),
            mnesia:transaction(fun() ->
                mnesia:write(#admin_user{
                    login = Login,
                    password = Password
                })
            end);
        _ ->
            lagger:error("Invalid admin_user config")
    end.

load_stations(InnerConfig) ->
    case proplists:get_value(stations, InnerConfig) of
        StationList when is_list(StationList) ->
            lists:foreach(
                fun({Num, Url}) ->
                    station_db:set_station(integer_to_binary(Num), Url)
                end,
                StationList
            );
        _ ->
            lagger:error("Invalid stations list in config")
    end.