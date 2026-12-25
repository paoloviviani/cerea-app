// Chats with the things a person's chats hold and a fresh seed doesn't: Office files a tool made, an
// artifact whose older versions were deleted, a long chat with branches, and a question nobody
// answered in time. The conversations are made through the web's own route; their messages are then
// written into the database as the server keeps them, since no model or tool here makes these.
// Copied beside run.mjs.
import { createHash, randomUUID } from "node:crypto";
import { crc32 } from "node:zlib";
import { GridFSBucket, ObjectId } from "mongodb";

/** A ZIP of stored (uncompressed) files, which is what an Office file is. */
function zip(files) {
	const parts = [], directory = [];
	let at = 0;
	for (const [name, content] of Object.entries(files)) {
		const data = Buffer.from(content), path = Buffer.from(name);
		const fields = Buffer.alloc(26); // version, flags, method, time, date, crc, sizes, name and extra length
		fields.writeUInt16LE(20, 0);
		fields.writeUInt16LE(0x21, 8); // 1 January 1980
		fields.writeUInt32LE(crc32(data), 10);
		fields.writeUInt32LE(data.length, 14);
		fields.writeUInt32LE(data.length, 18);
		fields.writeUInt16LE(path.length, 22);
		parts.push(Buffer.from("PK\x03\x04"), fields, path, data);
		const entry = Buffer.alloc(46);
		entry.write("PK\x01\x02");
		entry.writeUInt16LE(20, 4);
		fields.copy(entry, 6);
		entry.writeUInt32LE(at, 42);
		directory.push(entry, path);
		at += 4 + fields.length + path.length + data.length;
	}
	const listed = Buffer.concat(directory);
	const end = Buffer.alloc(22);
	end.write("PK\x05\x06");
	end.writeUInt16LE(Object.keys(files).length, 8);
	end.writeUInt16LE(Object.keys(files).length, 10);
	end.writeUInt32LE(listed.length, 12);
	end.writeUInt32LE(at, 16);
	return Buffer.concat([...parts, listed, end]);
}

const OFFICE = "application/vnd.openxmlformats-officedocument";
const xml = (body) => `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n${body}`;
const related = (type, target) =>
	xml(`<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">` +
		`<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/${type}" Target="${target}"/></Relationships>`);
const officeFile = (main, contentType, files) =>
	zip({
		"[Content_Types].xml": xml(`<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">` +
			`<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>` +
			`<Default Extension="xml" ContentType="application/xml"/>` +
			`<Override PartName="/${main}" ContentType="${OFFICE}.${contentType}+xml"/></Types>`),
		"_rels/.rels": related("officeDocument", main),
		...files,
	});

const word = () =>
	officeFile("word/document.xml", "wordprocessingml.document.main", {
		"word/document.xml": xml(`<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>` +
			`<w:p><w:r><w:t>Harbour report: the ferry Marigold ran on time.</w:t></w:r></w:p></w:body></w:document>`),
	});
const excel = () => {
	const cell = (ref, text) => `<c r="${ref}" t="inlineStr"><is><t>${text}</t></is></c>`;
	const main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
	return officeFile("xl/workbook.xml", "spreadsheetml.sheet.main", {
		"xl/workbook.xml": xml(`<workbook xmlns="${main}" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">` +
			`<sheets><sheet name="Crossings" sheetId="1" r:id="rId1"/></sheets></workbook>`),
		"xl/_rels/workbook.xml.rels": related("worksheet", "worksheets/sheet1.xml"),
		"xl/worksheets/sheet1.xml": xml(`<worksheet xmlns="${main}"><sheetData>` +
			`<row r="1">${cell("A1", "Month")}${cell("B1", "Crossings")}</row>` +
			`<row r="2">${cell("A2", "June")}${cell("B2", "412")}</row></sheetData></worksheet>`),
	});
};
const powerPoint = () =>
	officeFile("ppt/presentation.xml", "presentationml.presentation.main", {
		"ppt/presentation.xml": xml(`<p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">` +
			`<p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>`),
	});

/** Makes the chats and says their ids. `create` makes an empty conversation as the web does. */
export async function seedRealData({ db, create }) {
	const conversations = db.collection("conversations");
	const outputs = new GridFSBucket(db, { bucketName: "codeOutputs" });
	let clock = Date.now() - 3_600_000;
	const tick = () => new Date((clock += 1000));

	/** A chat of its own whose messages `write` adds, as a tree under the system message. */
	async function chat(title, write) {
		const made = await create();
		const _id = new ObjectId(made.conversationId);
		const kept = await conversations.findOne({ _id });
		const root = kept.messages.find((m) => m.id === made.root);
		const messages = [root];
		const add = (parent, from, content, extra = {}) => {
			const message = {
				id: randomUUID(), from, content, ancestors: [...(parent.ancestors ?? []), parent.id], children: [],
				createdAt: tick(), updatedAt: tick(), ...extra,
			};
			(parent.children ??= []).push(message.id);
			messages.push(message);
			return message;
		};
		const more = (await write({ add, root, conversationId: _id, userId: kept.userId })) ?? {};
		await conversations.updateOne({ _id }, { $set: { title, messages, updatedAt: new Date(), ...more } });
		return made.conversationId;
	}

	// Three files a tool made, listed by the reply and kept with the chat's results.
	const office = await chat("Harbour files", async ({ add, root, conversationId, userId }) => {
		const asked = add(root, "user", "Make me the report, the figures and the slides.");
		const reply = add(asked, "assistant", "Here are the three files.", { updates: [] });
		for (const [name, mime, bytes, version] of [
			["report.docx", `${OFFICE}.wordprocessingml.document`, word(), "doc_create"],
			["figures.xlsx", `${OFFICE}.spreadsheetml.sheet`, excel(), "sheet_create"],
			["slides.pptx", `${OFFICE}.presentationml.presentation`, powerPoint(), "slides_create"],
		]) {
			const sha256 = createHash("sha256").update(bytes).digest("hex");
			const gridFsId = new ObjectId();
			await new Promise((ok, no) => {
				const upload = outputs.openUploadStreamWithId(gridFsId, `${conversationId}-${sha256}`, {
					metadata: { conversation: String(conversationId), mime },
				});
				upload.on("error", no).on("finish", ok).end(bytes);
			});
			await db.collection("codeExecutionOutputs").insertOne({
				_id: new ObjectId(), conversationId, userId, sha256, name, mime, size: bytes.length, gridFsId,
				tool: version, version: 1, messageIds: [reply.id], createdAt: tick(),
			});
			reply.updates.push({ type: "file", name, sha: sha256, mime });
		}
	});

	// Twelve versions of a deck, nearly all of them changes of the one before; all but the newest
	// deleted, so what is left to apply the newest to is gone.
	const DECK = "harbour-deck";
	const slides = await chat("Harbour deck", ({ add, root }) => {
		let parent = root;
		const pruned = [];
		for (let n = 1; n <= 12; n++) {
			const tag = n === 1
				? `<artifact identifier="${DECK}" type="slides" title="Harbour deck">\n` +
					`<section><h1>Harbour deck</h1><p>Revision 1</p></section>\n<section><h2>Next steps</h2></section>\n</artifact>`
				: `<artifact identifier="${DECK}" type="update">\n<old_str>Revision ${n - 1}</old_str>\n` +
					`<new_str>Revision ${n}</new_str>\n</artifact>`;
			const asked = add(parent, "user", n === 1 ? "Make a short deck." : `Change it, round ${n}.`);
			parent = add(asked, "assistant", `${tag}\n\nDone.`);
			if (n < 12) pruned.push(`${parent.id}:0`);
		}
		return { prunedArtifactVersions: pruned };
	});

	// 75 questions and their answers, one of them answered twice, with an artifact made early
	// (outside the newest page the app reads first) and changed twice later.
	const long = await chat("Long harbour talk", ({ add, root }) => {
		let parent = root;
		const more = "The tide turns twice a day, and the harbour master writes each turn down.\n\n".repeat(3);
		for (let n = 1; n <= 75; n++) {
			const asked = add(parent, "user", n === 1 ? "Where does the ferry Marigold moor?" : `Tide question ${n}`);
			let answer = `Tide answer ${n}. ${more}`;
			if (n === 10) {
				answer += '\n<artifact identifier="tide-table" type="code" language="python" title="Tide table">\n' +
					"# tide table\nhigh = '06:10'\nlow = '12:25'\n</artifact>";
			}
			const update = (old, now) =>
				`\n<artifact identifier="tide-table" type="update">\n<old_str>${old}</old_str>\n<new_str>${now}</new_str>\n</artifact>`;
			if (n === 40) answer += update("high = '06:10'", "high = '06:40'");
			if (n === 73) answer += update("low = '12:25'", "low = '12:55'  # checked at the end");
			if (n === 75) answer = "The lighthouse keeper says goodnight.";
			// The other answer is the older one: the chat opens on the newer.
			if (n === 30) add(asked, "assistant", "Another answer, not the one kept.");
			parent = add(asked, "assistant", answer);
		}
	});

	// A question the assistant asked, never answered, past its time: the reply still says it waits.
	const expired = await chat("Which berth", async ({ add, root, conversationId, userId }) => {
		const asked = add(root, "user", "Book a berth for the Marigold.");
		const elicitationId = randomUUID();
		const toolUuid = randomUUID();
		const past = new Date(Date.now() - 3_600_000);
		const request = {
			elicitationId, source: "assistant", server: "assistant", mode: "form", message: "Which berth should I book?",
			fields: [{ kind: "select", name: "berth", title: "Berth", required: true, multiple: false,
				options: [{ value: "north", label: "North quay" }, { value: "south", label: "South quay" }] }],
		};
		const reply = add(asked, "assistant", "I need to know one thing first.", {
			updates: [{ type: "elicitation", subtype: "request", request, toolUuid, expiresAt: past.getTime() }],
			// How far its log went, which the server keeps for a day only: without it the reply would be
			// read from a log that isn't there, and show nothing.
			materializedSeq: 3,
		});
		await db.collection("mcpElicitations").insertOne({
			_id: new ObjectId(), elicitationId, conversationId, status: "pending", request, expiresAt: past,
			pending: { kind: "ask", messageId: reply.id, toolCallId: "call-berth", toolUuid },
			createdAt: past, updatedAt: past,
		});
		await db.collection("turnStates").insertOne({
			_id: new ObjectId(), conversationId, messageId: reply.id, userId, status: "awaiting_input",
			producerId: randomUUID(), createdAt: past, updatedAt: new Date(),
		});
	});

	return { office, slides, long, expired };
}
