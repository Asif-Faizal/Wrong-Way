-- Google joins the ways to sign in.
alter table identities drop constraint identities_provider_check;
alter table identities add constraint identities_provider_check check (provider in ('google', 'apple', 'play_games'));
