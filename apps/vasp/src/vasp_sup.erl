-module(vasp_sup).

-behaviour(supervisor).

-export([init/1, start_link/0]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    SupFlags = {one_for_one, 5, 1},

    Loader = {
        station_loader,
        {station_loader, start_link, []},
        transient,
        5000,
        worker,
        [station_loader]
    },

    Http = {
        http_handler,
        {http_handler, start, []},
        transient,
        5000,
        worker,
        [http_handler]
    },

    StationManager = {
        station_manager,
        {station_manager, start_link, []},
        transient,
        5000,
        worker,
        [station_manager]
    },

    {ok, LocalIp} = application:get_env(vasp_sup, local_ip),
    {ok, LocalPort} = application:get_env(vasp_sup, local_port),

    Sip = nksip:get_sup_spec(vasp_server, #{
        sip_from => "sip:server@" ++ binary_to_list(LocalIp),
        plugins => [nksip_refer],
        sip_local_host => binary_to_list(LocalIp),
        listener => vasp_server,
        sip_listen => "<sip:all:" ++ binary_to_list(LocalPort) ++ ";transport=udp>"
    }),

    {ok, {SupFlags, [StationManager, Loader, Http, Sip]}}.
