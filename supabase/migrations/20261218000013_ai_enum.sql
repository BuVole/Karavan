-- Nový druh zdroje pro fakta dohledaná AI na webu (samostatná migrace: nová hodnota enumu
-- nesmí být použitá ve stejné transakci, ve které vznikla).
alter type source_kind add value if not exists 'ai';
