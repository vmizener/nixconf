# Provider firewall port catalog mirroring nixpkgs `services.music-assistant`.
{
  airplay = {
    tcp = [
      5000
      7000
    ];
    udpRanges = [
      {
        from = 32768;
        to = 65535;
      }
    ];
  };
  airplay_receiver = {
    tcpRanges = [
      {
        from = 7000;
        to = 7999;
      }
    ];
    udpRanges = [
      {
        from = 6001;
        to = 6011;
      }
    ];
  };
  ariacast_receiver = {
    tcp = [12889];
    udp = [12888];
  };
  snapcast = {
    tcp = [1780];
  };
  spotify_connect = {
    tcpRanges = [
      {
        from = 32768;
        to = 65535;
      }
    ];
  };
  squeezelite = {
    tcp = [
      3483
      9000
      9090
    ];
    udp = [3483];
  };
}
